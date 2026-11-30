// =============================================================================
//  Exchange Log Report - engine, result of a message
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The result of a message and of each of its recipients, from the tracking events of its journey. The vocabulary (families, codes, marks) is in
//  Engine.Vocabulary.cs; the words that describe a result are in Report.reasons.json (the page) and in Texts below (the engine: the CSV and the
//  stored sentences), and a test keeps the two equal.
//
//  A message is one or more sendings: one entry into the organization and everything that follows from it. Each sending has its own recipient
//  results; the row of the message shows the latest sending. Inside a sending the events are read in travel order, a terminal event closes a
//  recipient, a later terminal event of another kind replaces it and marks the message as contradictory, and the last hand-off is qualified when
//  every server of the journey is known.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    internal sealed class RecipientResult
    {
        public string Address, Detail, Reason, MemberOf;
        public ResultCode Code;
        /// <summary>When the event that decided the result happened (UTC milliseconds); 0 when there is none.</summary>
        public long TimeMs;
        /// <summary>The server the result is about (the one that holds the message, or the one the message was handed to).</summary>
        public string Where;
        /// <summary>A recipient that is not counted: a distribution list, an address replaced by another.</summary>
        public bool Counted { get { return ResultModel.FamilyOf(Code) != ResultFamily.NotARecipient; } }
    }

    internal sealed class Sending
    {
        public int Number;
        public long StartMs, EndMs;
        public string Sender, Subject;
        public long Size;
        public List<RecipientResult> Recipients = new List<RecipientResult>();
        /// <summary>Every recipient of the sending, listed or not (null for the older sendings of a message that was sent very often).</summary>
        public List<RecipientResult> All;
        /// <summary>Recipients of the sending that are counted but not listed in Recipients (a list of thousands of members shows its first lines).</summary>
        public int Omitted;
        /// <summary>The number of counted recipients by result code, all of them, listed or not.</summary>
        public Dictionary<ResultCode, int> Counts = new Dictionary<ResultCode, int>();
        /// <summary>Deferrals read in the sending, and the time of the first one.</summary>
        public int Defers;
        public long FirstDeferMs;
    }

    internal sealed class MessageResult
    {
        public ResultFamily Family; public ResultCode Code; public string Headline;      // the sentence of the list
        public int Sendings = 1; public MessageMarks Marks; public List<Sending> SendingList = new List<Sending>();
        public string ReportOf, ReportedBy;                                               // linked Message-IDs, never merged
        /// <summary>Events the model does not know, by name: shown in the chronology and counted, never decisive.</summary>
        public Dictionary<string, int> UnknownEvents = new Dictionary<string, int>(StringComparer.Ordinal);
        /// <summary>Sendings of the journey that are not in SendingList (only the latest ones keep their recipient results).</summary>
        public int SendingsNotListed;
        /// <summary>Counted recipients of the latest sending.</summary>
        public int Recipients;
        /// <summary>Distinct rule identifiers the events of the journey name (agent events), for the notes of the report.</summary>
        public List<string> RuleIds = new List<string>();
        public string Pill { get { return ResultModel.Label(Code); } }
    }

    /// <summary>What the rules of a result read besides the events of one journey.</summary>
    internal sealed class ResultContext
    {
        /// <summary>The proof rules of the external hand-off and the servers whose logs are collected (null: nothing is proven, no server is known).</summary>
        public MailFlowRules Rules;
        /// <summary>Transport rules, Send connectors and Edge servers of the Discover snapshots (null: nothing is known).</summary>
        public DirectoryLookup Directory;
        /// <summary>The end of the logs for every server (UTC milliseconds); 0 when it is not known.</summary>
        public long EndOfLogsMs;
        /// <summary>The end of the logs of one server; when it is null or answers 0, EndOfLogsMs holds.</summary>
        public Func<string, long> EndOfLogsOf;
        /// <summary>After this long a message that was waiting is read as "no later event" (the expiry time of Exchange).</summary>
        public long ExpiryMs = 172800000L;
        /// <summary>A message received this recently before the end of the logs of its server is "in progress".</summary>
        public long InProgressMs = 300000L;
        /// <summary>A host name or an address is an Edge Transport server of the organization (default: the Discover snapshots).</summary>
        public Func<string, bool> IsEdge;
        /// <summary>The Message-ID of the report that names a message as its original (null when none is known).</summary>
        public Func<string, string> ReportedBy;
        /// <summary>The report of an Edge server exists (the detail line of "Sent to Edge" then points to it).</summary>
        public Func<string, bool> EdgeReportExists;
        /// <summary>When a host was an Edge server in an older Discover snapshot but is not in the latest one (UTC milliseconds; 0 when it never was): the result stays "Sent to next hop" and says so.</summary>
        public Func<string, long> EdgeAsOf;
        /// <summary>The zone of the times the sentences quote.</summary>
        public TimeZoneInfo Zone = TimeZoneInfo.Utc;
        /// <summary>Only the latest sendings keep their recipient results, and a sending keeps at most this many recipient lines.</summary>
        public int MaxSendingDetails = 20, MaxRecipientResults = 500;
        /// <summary>Only the codes, the family, the sendings and the marks are wanted (the stored result): the sentences are not built.</summary>
        public bool CodesOnly;
        /// <summary>Taken around every call into Directory: a report classifies several messages at once.</summary>
        public readonly object Sync = new object();
    }

    internal static class ResultModel
    {
        /// <summary>The version of the rules that wrote a stored result.</summary>
        internal const int RulesVersion = 2;

        internal static ResultFamily FamilyOf(ResultCode code) { return (ResultFamily)((int)code / 100); }

        /// <summary>
        /// The pill of a result: a function of the code, not of the family. Every last hand-off to a server whose logs are not collected reads
        /// "Sent to next hop", whether or not it is proven to leave the organization; only a next hop that is certainly an Edge server of the
        /// organization reads "Sent to Edge". A list, an address replaced by another and a redirection have no pill.
        /// </summary>
        internal static string Label(ResultCode code)
        {
            switch (code)
            {
                case ResultCode.DeliveredToMailbox:
                case ResultCode.DuplicateIgnored: return "Delivered";
                case ResultCode.NextHop:
                case ResultCode.NextHopOutside:
                case ResultCode.NextHopExchangeOnline: return "Sent to next hop";
                case ResultCode.NextHopEdge: return "Sent to Edge";
                case ResultCode.CollectedServerNoEvent:
                case ResultCode.ReceivedNoLaterEvent: return "No later event";
                case ResultCode.DelayedInQueue:
                case ResultCode.AwaitingModeration:
                case ResultCode.InProgress: return "Pending";
                case ResultCode.SuppressedByDesign: return "Not sent, by design";
                case ResultCode.SmtpRejected:
                case ResultCode.SmtpRetryAsked:
                case ResultCode.SmtpNotCompleted: return "Refused (SMTP)";
                case ResultCode.Unknown: return "Unknown";
                default: return FamilyOf(code) == ResultFamily.NotDelivered ? "Not delivered" : "";
            }
        }

        /// <summary>The value of the list filter of a family. "Sent to next hop" holds the hand-offs to an Edge server too.</summary>
        internal static string FamilyLabel(ResultFamily family)
        {
            switch (family)
            {
                case ResultFamily.Delivered: return "Delivered";
                case ResultFamily.SentToNextHop: return "Sent to next hop";
                case ResultFamily.EndNotVisible: return "No later event";
                case ResultFamily.Pending: return "Pending";
                case ResultFamily.NotDelivered: return "Not delivered";
                case ResultFamily.NotSentByDesign: return "Not sent, by design";
                case ResultFamily.RefusedAtTheDoor: return "Refused (SMTP)";
                default: return "";
            }
        }

        /// <summary>
        /// The family of a status written by the earlier rules (not case sensitive); None for a status that is not listed. The same table as the
        /// stored family of schema 14 (Store.LegacyResultFamily): a message with a delivered recipient is Delivered, whatever else happened to the
        /// others, so that nothing that was green becomes red; the statuses of a recipient and of the SMTP-only rows are added.
        /// </summary>
        internal static ResultFamily FamilyOfLegacyStatus(string status)
        {
            if (status == null) return ResultFamily.None;
            switch (status.Trim().ToUpperInvariant())
            {
                case "DELIVERED":
                case "DELIVERED AND SENT TO EXTERNAL":
                case "DELIVERED AND HANDED OFF": return ResultFamily.Delivered;
                case "SENT TO EXTERNAL":
                case "HANDED OFF":
                case "HANDED OFF OUTSIDE COLLECTION":
                case "SENT (SMTP)": return ResultFamily.SentToNextHop;
                case "IN TRANSIT":
                case "ACCEPTED (SMTP)": return ResultFamily.EndNotVisible;
                case "DEFERRED": return ResultFamily.Pending;
                case "FAILED":
                case "PARTIALLY FAILED":
                case "POISON":
                case "DROPPED":
                case "PARTIALLY DROPPED": return ResultFamily.NotDelivered;
                case "SUPPRESSED":
                case "SUPPRESSED (BY DESIGN)": return ResultFamily.NotSentByDesign;
                case "DEFERRED (SMTP)":
                case "REJECTED (SMTP)":
                case "NOT COMPLETED (SMTP)": return ResultFamily.RefusedAtTheDoor;
                default: return ResultFamily.None;
            }
        }

        /// <summary>The result of a message, with the nothing-known context (no proof of outside, no server collected, no Edge, no end of the logs).</summary>
        internal static MessageResult Classify(ReportBuilder.Journey journey, ReportBuilder.JourneySummary summary, MailFlowRules rules, DirectoryLookup directory, long endOfLogsMs, long expiryMs)
        {
            var context = new ResultContext { Rules = rules, Directory = directory, EndOfLogsMs = endOfLogsMs };
            if (expiryMs > 0) context.ExpiryMs = expiryMs;
            return ClassifyJourney(journey, context);
        }

        // ------------------------------------------------------------------ the words

        /// <summary>
        /// The detail line of a result: {name} is a value of the log, [text with {name}] is left out when a value inside it is empty. The same
        /// sentences are in the "results.details" of Report.reasons.json.
        /// </summary>
        internal static readonly IReadOnlyDictionary<ResultCode, string> Texts = new Dictionary<ResultCode, string>
        {
            { ResultCode.Unknown, "The logs do not say what happened to this recipient." },
            { ResultCode.DeliveredToMailbox, "Delivered to the mailbox[, in the folder \"{folder}\"]." },
            { ResultCode.DuplicateIgnored, "Already delivered: the duplicate was ignored." },
            { ResultCode.NextHop, "Sent to {host}[ through the connector \"{connector}\"]. Its logs are not collected: the end of the route is not visible.[ {hint}]" },
            { ResultCode.NextHopOutside, "Sent to {host}[ through the connector \"{connector}\"], outside the organization. {host} accepted it. What happens next is not in your logs." },
            { ResultCode.NextHopExchangeOnline, "Sent to Exchange Online[ through the connector \"{connector}\"]. What happens there is not in your logs." },
            { ResultCode.NextHopEdge, "Sent to {host}, an Edge server of your organization. Its logs are not in this report.[ {edgeReport}]" },
            { ResultCode.CollectedServerNoEvent, "Passed to {server}; nothing is logged there yet for this message." },
            { ResultCode.ReceivedNoLaterEvent, "Received by {server}; no later event in the logs." },
            { ResultCode.DelayedInQueue, "Delayed: still in a queue on {server} at the end of the logs ({end}).[ Last try {lastTry}.][ Reason: {reason}.]" },
            { ResultCode.AwaitingModeration, "Waiting for the approval of a moderator at the end of the logs ({end})." },
            { ResultCode.InProgress, "In progress: received {minutes} min before the end of the logs ({end})." },
            { ResultCode.RejectedByTransportRule, "Rejected by a transport rule[ \"{rule}\"][ (identifier {identifier})].[ Reason given by the rule: \"{text}\".]" },
            { ResultCode.RejectedByDestination, "Rejected by the destination server[ {host}].[ Its answer: \"{text}\".]" },
            { ResultCode.RecipientNotFound, "Recipient not found: this address does not exist in your organization." },
            { ResultCode.MailboxFull, "Mailbox full." },
            { ResultCode.NotAllowed, "Not allowed: {reason}." },
            { ResultCode.Expired, "Expired: the server tried for {duration}, then gave up." },
            { ResultCode.ModeratorRejected, "Rejected by a moderator." },
            { ResultCode.ModerationExpired, "No moderator answered in time: the approval expired." },
            { ResultCode.DeletedByRuleOrAgent, "Deleted by a transport rule or a transport agent[ \"{rule}\"][ (identifier {identifier})]. No report was sent to the sender." },
            { ResultCode.Poison, "Set aside as a poison message[ on {server}]." },
            { ResultCode.CouldNotBeDelivered, "Could not be delivered.[ Reason given by the server: \"{text}\".]" },
            { ResultCode.SuppressedByDesign, "{reason}." },
            { ResultCode.SmtpRejected, "Refused during the SMTP conversation.[ Answer of the server: \"{text}\".]" },
            { ResultCode.SmtpRetryAsked, "The server asked the sender to try again later.[ Its answer: \"{text}\".]" },
            { ResultCode.SmtpNotCompleted, "The sender left before sending the message." },
            { ResultCode.ListExpanded, "Replaced by its {n} members." },
            { ResultCode.AddressResolved, "Address replaced by {address} (same recipient)." },
            { ResultCode.Redirected, "Redirected to {address}." }
        };

        /// <summary>Additions to a detail line, when they apply.</summary>
        internal const string HintForeignDomain = "The domain of the recipient is not one of yours.",
            EdgeReport = "The report made on the Edge shows what happened next.",
            EdgeAsKnown = "Edge server as known on {date}: run Discover again.";

        /// <summary>The phrase of a code inside a headline: singular and plural ("2 mailboxes full", "1 recipient not found").</summary>
        internal static readonly IReadOnlyDictionary<ResultCode, string[]> Reasons = new Dictionary<ResultCode, string[]>
        {
            { ResultCode.RejectedByTransportRule, new[] { "rejected by a transport rule", "rejected by a transport rule" } },
            { ResultCode.RejectedByDestination, new[] { "rejected by the destination server", "rejected by the destination server" } },
            { ResultCode.RecipientNotFound, new[] { "recipient not found", "recipients not found" } },
            { ResultCode.MailboxFull, new[] { "mailbox full", "mailboxes full" } },
            { ResultCode.NotAllowed, new[] { "not allowed", "not allowed" } },
            { ResultCode.Expired, new[] { "expired", "expired" } },
            { ResultCode.ModeratorRejected, new[] { "rejected by a moderator", "rejected by a moderator" } },
            { ResultCode.ModerationExpired, new[] { "approval expired", "approval expired" } },
            { ResultCode.DeletedByRuleOrAgent, new[] { "deleted by a transport rule or agent", "deleted by a transport rule or agent" } },
            { ResultCode.Poison, new[] { "set aside as a poison message", "set aside as a poison message" } },
            { ResultCode.CouldNotBeDelivered, new[] { "could not be delivered", "could not be delivered" } },
            { ResultCode.DelayedInQueue, new[] { "still in a queue on {server}", "still in a queue on {server}" } },
            { ResultCode.AwaitingModeration, new[] { "waiting for the approval of a moderator", "waiting for the approval of a moderator" } },
            { ResultCode.InProgress, new[] { "in progress", "in progress" } },
            { ResultCode.SuppressedByDesign, new[] { "{reason}", "{reason}" } }
        };

        /// <summary>The marks as the banner reads them ({recipient} and {n} are filled by the caller).</summary>
        internal static readonly IReadOnlyDictionary<MessageMarks, string> MarkTexts = new Dictionary<MessageMarks, string>
        {
            { MessageMarks.SeveralSendings, "This Message-ID was used for {n} sendings. They are shown separately." },
            { MessageMarks.DifferentMessages, "This Message-ID was used for different messages. The application that sends them uses the same identifier each time. Results are given per sending, never added together." },
            { MessageMarks.NotSure, "The tool could not tell whether these steps belong to one sending or two. Read them as one, with care." },
            { MessageMarks.ContradictoryEvents, "The logs hold two different ends for {recipient}. The last one is shown." },
            { MessageMarks.CutInStorage, "The list of recipients is longer than what is stored. The counts come from the recipient count of the server." }
        };

        /// <summary>A template filled: {name} replaced, [text] dropped when a value inside it is empty.</summary>
        internal static string Fill(string template, IDictionary<string, string> values)
        {
            var sb = new StringBuilder(template.Length + 32);
            int i = 0;
            while (i < template.Length)
            {
                char c = template[i];
                if (c == '[')
                {
                    int end = template.IndexOf(']', i + 1);
                    if (end < 0) { sb.Append(c); i++; continue; }
                    bool all;
                    string part = FillPart(template.Substring(i + 1, end - i - 1), values, out all);
                    if (all) sb.Append(part);
                    i = end + 1;
                }
                else if (c == '{')
                {
                    int end = template.IndexOf('}', i + 1);
                    if (end < 0) { sb.Append(c); i++; continue; }
                    string v;
                    values.TryGetValue(template.Substring(i + 1, end - i - 1), out v);
                    sb.Append(v ?? "");
                    i = end + 1;
                }
                else { sb.Append(c); i++; }
            }
            return sb.ToString();
        }

        static string FillPart(string part, IDictionary<string, string> values, out bool complete)
        {
            complete = true;
            var sb = new StringBuilder(part.Length + 16);
            for (int i = 0; i < part.Length; i++)
            {
                if (part[i] == '{')
                {
                    int end = part.IndexOf('}', i + 1);
                    if (end < 0) { sb.Append(part[i]); continue; }
                    string v;
                    values.TryGetValue(part.Substring(i + 1, end - i - 1), out v);
                    if (string.IsNullOrEmpty(v)) complete = false;
                    sb.Append(v ?? "");
                    i = end;
                }
                else sb.Append(part[i]);
            }
            return sb.ToString();
        }

        static readonly string DeliveredText = Fill(Texts[ResultCode.DeliveredToMailbox], new Dictionary<string, string>()).Trim();

        // Set by ClassifyJourney for the length of one call when the context wants the codes only: the sentences are then not built.
        [ThreadStatic] static bool _codesOnly;

        static string Detail(ResultCode code, Dictionary<string, string> values)
        {
            if (_codesOnly) return "";
            string template;
            return Texts.TryGetValue(code, out template) ? Fill(template, values).Trim() : "";
        }

        // ------------------------------------------------------------------ one event

        /// <summary>One tracking event of a journey, read once.</summary>
        sealed class Ev
        {
            public object[] Row;
            public long T;
            public string Server, Evt, Source, InternalId, Network, Status;
            // Read from the row when a rule needs them: most events never do.
            public string Sender { get { return Cell(Row, 6); } }
            public string Subject { get { return Cell(Row, 11); } }
            public string Related { get { return Cell(Row, 18); } }
            public string Reference { get { return Cell(Row, 19); } }
            public string Custom { get { return Cell(Row, 22); } }
            public string Context { get { return Cell(Row, 16); } }
            public string Connector { get { return Cell(Row, 15); } }
            public string PeerHost { get { return Cell(Row, 14); } }
            public string PeerIp { get { return Cell(Row, 20); } }            public string[] Rcpts;
            public string RcText;
            public bool RcCut;
            public long Size, Count;
            public bool Cut;
            public int Seq;
            public double Rank;
            public string ServerKey;
            string _peerKey;
            bool _peerRead;
            /// <summary>The next host of the event (server-hostname, else server-ip) as MailFlowRules compares it; read when a rule needs it.</summary>
            public string PeerKey { get { if (!_peerRead) { _peerKey = MailFlowRules.PeerKey(PeerHost, PeerIp); _peerRead = true; } return _peerKey; } }
        }

        static string Cell(object[] row, int i)
        {
            if (row == null || i >= row.Length || row[i] == null || row[i] is DBNull) return null;
            string s = row[i] as string ?? Convert.ToString(row[i], CultureInfo.InvariantCulture);
            return s.Length == 0 ? null : s;
        }

        static long Num(object[] row, int i)
        {
            if (row == null || i >= row.Length || row[i] == null || row[i] is DBNull) return 0;
            try { return Convert.ToInt64(row[i], CultureInfo.InvariantCulture); } catch (FormatException) { return 0; } catch (InvalidCastException) { return 0; } catch (OverflowException) { return 0; }
        }

        // The order of the steps of one instant, as the route reads it: the receipt, the routing, the hand-over, the delivery.
        static readonly Dictionary<string, double> Ranks = new Dictionary<string, double>(StringComparer.Ordinal) {
            { "RECEIVE", 0 }, { "SUBMIT", 1 }, { "INITMESSAGECREATED", 1 }, { "RESUBMIT", 1.5 }, { "RESOLVE", 2 }, { "REDIRECT", 2 }, { "EXPAND", 2 },
            { "DUPLICATEEXPAND", 2 }, { "DUPLICATEREDIRECT", 2 }, { "AGENTINFO", 3 }, { "TRANSFER", 4 }, { "DROP", 5 }, { "FAIL", 5 }, { "DEFER", 5 },
            { "POISONMESSAGE", 5 }, { "DELIVERFAIL", 5.5 }, { "SEND", 6 }, { "SENDEXTERNAL", 6 }, { "DELIVER", 7 }, { "DUPLICATEDELIVER", 7 },
            { "PROCESSMEETINGMESSAGE", 7.5 }, { "DSN", 8 }, { "BADMAIL", 8 }, { "MODERATIONEXPIRE", 8 } };

        // Events the model knows. An event that is not here is shown under its own name, counted, and never changes a result.
        static readonly HashSet<string> Known = new HashSet<string>(StringComparer.Ordinal) {
            "RECEIVE", "SUBMIT", "SEND", "SENDEXTERNAL", "DELIVER", "DUPLICATEDELIVER", "FAIL", "DEFER", "DROP", "EXPAND", "RESOLVE", "REDIRECT", "TRANSFER",
            "AGENTINFO", "DSN", "INITMESSAGECREATED", "MODERATORAPPROVE", "MODERATORREJECT", "MODERATIONEXPIRE", "MODERATORSALLNDR", "POISONMESSAGE", "BADMAIL",
            "SUBMITDEFER", "SUBMITFAIL", "RESUBMIT", "RESUBMITDEFER", "RESUBMITFAIL", "THROTTLE", "PROCESS", "PROCESSMEETINGMESSAGE", "NOTIFYMAPI", "LOAD",
            "SUPPRESSED", "DUPLICATEEXPAND", "DUPLICATEREDIRECT", "DELIVERFAIL", "HARECEIVE", "HADISCARD", "HAREDIRECT", "HAREDIRECTFAIL" };

        // The key of a server name, remembered: a journey names a few servers many times.
        static readonly System.Collections.Concurrent.ConcurrentDictionary<string, string> ServerKeys = new System.Collections.Concurrent.ConcurrentDictionary<string, string>(StringComparer.Ordinal);

        static string KeyOf(string server)
        {
            string key;
            if (ServerKeys.TryGetValue(server, out key)) return key;
            if (ServerKeys.Count > 4096) ServerKeys.Clear();
            key = MailFlowRules.ServerKey(server);
            ServerKeys[server] = key;
            return key;
        }

        static readonly string[] NoAddresses = new string[0];

        /// <summary>The addresses of a ';' list, trimmed, without the empty ones.</summary>
        static string[] SplitAddresses(string text)
        {
            if (text == null) return NoAddresses;
            int count = 1;
            for (int at = text.IndexOf(';'); at >= 0; at = text.IndexOf(';', at + 1)) count++;
            if (count == 1)
            {
                int a1 = 0, b1 = text.Length;
                while (a1 < b1 && char.IsWhiteSpace(text[a1])) a1++;
                while (b1 > a1 && char.IsWhiteSpace(text[b1 - 1])) b1--;
                if (b1 == a1) return NoAddresses;
                return new[] { a1 == 0 && b1 == text.Length ? text : text.Substring(a1, b1 - a1) };
            }
            var list = new string[count];
            int n = 0, start = 0;
            while (start <= text.Length)
            {
                int i = text.IndexOf(';', start);
                if (i < 0) i = text.Length;
                int a = start, b = i;
                while (a < b && char.IsWhiteSpace(text[a])) a++;
                while (b > a && char.IsWhiteSpace(text[b - 1])) b--;
                if (b > a) list[n++] = a == 0 && b == text.Length ? text : text.Substring(a, b - a);
                start = i + 1;
            }
            if (n == 0) return NoAddresses;
            if (n < count) Array.Resize(ref list, n);
            return list;
        }

        /// <param name="previous">The event read before this one: the list of recipients is shared when it is the same text (the events of one journey often name the same recipients).</param>
        static Ev Read(object[] e, int seq, Ev previous = null)
        {
            // e: 0 message_id, 1 time_ms, 2 server, 3 event_id, 4 source, 5 internal_id, 6 sender, 7 recipients, 8 recipient_status, 9 recipient_count, 10 total_bytes,
            //    11 subject, 12 client_ip, 13 client_host, 14 server_host, 15 connector, 16 source_context, 17 directionality, 18 related_recipient, 19 reference,
            //    20 server_ip, 21 network_id, 22 custom_data (the last two when the caller reads them)
            var v = new Ev {
                Row = e, T = Num(e, 1), Server = Cell(e, 2) ?? "", Evt = (Cell(e, 3) ?? "").ToUpperInvariant(), Source = Cell(e, 4), InternalId = Cell(e, 5),
                Status = Cell(e, 8), Count = Num(e, 9), Size = Num(e, 10), Network = Cell(e, 21), Seq = seq };
            string rc = Cell(e, 7);
            v.RcText = rc;
            if (previous != null && rc != null && string.Equals(previous.RcText, rc, StringComparison.Ordinal)) { v.Rcpts = previous.Rcpts; v.Cut = previous.RcCut; }
            else
            {
                v.Rcpts = SplitAddresses(rc);
                // The stored list stops at 8,000 characters and the stored status at 2,000, with "..." after the cut: the last address is cut too and is left out.
                if (rc != null && rc.Length >= 8003 && rc.EndsWith("...", StringComparison.Ordinal) && v.Rcpts.Length > 0) { v.Cut = true; v.RcCut = true; v.Rcpts = v.Rcpts.Take(v.Rcpts.Length - 1).ToArray(); }
            }
            if (v.Status != null && v.Status.Length >= 2003 && v.Status.EndsWith("...", StringComparison.Ordinal)) v.Cut = true;
            double rank;
            v.Rank = Ranks.TryGetValue(v.Evt, out rank) ? rank : 5;
            v.ServerKey = KeyOf(v.Server);
            return v;
        }

        // ------------------------------------------------------------------ one recipient

        sealed class RState
        {
            public string Address, MemberOf, Reason, RuleId, RuleAction, FolderName;
            public bool Alias, IsList, Contradictory;
            public ResultCode AliasCode, Terminal;
            public long TerminalT;
            public string TerminalServer;
            public Ev TerminalEv;
            public int Kind;                         // 0 nothing, 1 received, 2 handed off, 3 delayed, 4 awaiting a moderator
            public long KindT;
            public string KindServer;
            public Ev Hand;
            public string HandReply;
            public string DeferReason;
            public long LastDeferT;
            public int Members;
            public string AliasTarget;
            public int DeferCount;
        }

        // ------------------------------------------------------------------ the classification

        static readonly Regex HybridRx = new Regex(@"^Outbound to Office 365", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex EnhancedRx = new Regex(@"^\s*(\d{3})[ -](\d\.\d{1,3}\.\d{1,3})\s*", RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex CodeTokenRx = new Regex(@"^[A-Za-z][A-Za-z0-9_.:]*;\s*", RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex FolderRx = new Regex(@"DefaultFolderType:(\w+)", RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex ItemIdRx = new Regex(@"^[0-9A-F]{8,}$", RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex IsoTimeRx = new Regex(@"^\d{4}-\d\d-\d\dT\d", RegexOptions.CultureInvariant | RegexOptions.Compiled, TimeSpan.FromSeconds(2));
        static readonly Regex TransportTextRx = new Regex(@"^\d{3}[ -]\d\.\d+\.\d+|RESOLVER\.|QUEUE\.|StoreDriver\.", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase | RegexOptions.Compiled, TimeSpan.FromSeconds(2));

        /// <summary>
        /// The rules a stored custom_data names: "ruleId=<id>;action=<a>;mode=<m>", the rules separated by '|'. A segment without a rule identifier is skipped;
        /// a key that is absent is null.
        /// </summary>
        internal static List<RuleSeen> ParseRules(string custom, long time)
        {
            var list = new List<RuleSeen>();
            if (string.IsNullOrEmpty(custom)) return list;
            foreach (var segment in custom.Split('|'))
            {
                string id = null, action = null, mode = null;
                foreach (var pair in segment.Split(';'))
                {
                    int eq = pair.IndexOf('=');
                    if (eq <= 0) continue;
                    string key = pair.Substring(0, eq).Trim(), value = pair.Substring(eq + 1).Trim();
                    if (value.Length == 0 || value.Length > 100) continue;
                    if (string.Equals(key, "ruleId", StringComparison.OrdinalIgnoreCase)) id = value.ToLowerInvariant();
                    else if (string.Equals(key, "action", StringComparison.OrdinalIgnoreCase)) action = value;
                    else if (string.Equals(key, "mode", StringComparison.OrdinalIgnoreCase)) mode = value;
                }
                if (id != null) list.Add(new RuleSeen { T = time, Id = id, Action = action, Mode = mode });
            }
            return list;
        }
        static bool Has(string text, string part) { return text != null && text.IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0; }

        /// <summary>The sentence a server or a rule wrote, without its status code and its code word: "550 5.7.1 TRANSPORT.RULES.RejectMessage; text" gives "text".</summary>
        internal static string ReasonText(string status)
        {
            if (string.IsNullOrWhiteSpace(status)) return null;
            string t = status.Trim();
            var led = Regex.Match(t, @"\{LED=([^}]*)\}", RegexOptions.CultureInvariant, TimeSpan.FromSeconds(2));
            if (led.Success) t = led.Groups[1].Value.Trim();
            try
            {
                var m = EnhancedRx.Match(t);
                if (m.Success) t = t.Substring(m.Length);
                var token = CodeTokenRx.Match(t);
                if (token.Success) t = t.Substring(token.Length);
                else if (Regex.IsMatch(t, @"^[A-Za-z][A-Za-z0-9_.]*\.[A-Za-z0-9_.]+$", RegexOptions.CultureInvariant, TimeSpan.FromSeconds(2))) t = "";
            }
            catch (RegexMatchTimeoutException) { }
            t = t.Trim().Replace("\"", "'");
            if (t.Length == 0) return null;
            return Identity.Cap(t, 300);
        }

        static string Time(long ms, ResultContext ctx)
        {
            if (_codesOnly) return "";
            return ms <= 0 ? "" : TimeUtil.Format(ms, ctx.Zone ?? TimeZoneInfo.Utc, "yyyy-MM-dd HH:mm");
        }

        /// <summary>A duration the way a sentence says it: "under a minute", "12 min", "3 h 05 min", "2 d 04 h".</summary>
        internal static string Span(long ms)
        {
            if (ms < 0) ms = 0;
            long minutes = ms / 60000;
            if (minutes < 1) return "under a minute";
            if (minutes < 60) return minutes.ToString(CultureInfo.InvariantCulture) + " min";
            if (minutes < 1440) return (minutes / 60).ToString(CultureInfo.InvariantCulture) + " h " + (minutes % 60).ToString("00", CultureInfo.InvariantCulture) + " min";
            return (minutes / 1440).ToString(CultureInfo.InvariantCulture) + " d " + (minutes % 1440 / 60).ToString("00", CultureInfo.InvariantCulture) + " h";
        }

        static string Plural(long n, string one, string many) { return n.ToString(CultureInfo.InvariantCulture) + " " + (n == 1 ? one : many); }

        internal sealed class RuleSeen { public long T; public string Id, Action, Mode; }

        /// <summary>
        /// The result of a message from the events of its journey (the rows of ReportBuilder.Journey, with the network identifier at index 21 and the
        /// custom data at index 22 when the caller reads them). A journey without events has no result.
        /// </summary>
        internal static MessageResult ClassifyJourney(ReportBuilder.Journey journey, ResultContext ctx)
        {
            bool previous = _codesOnly;
            _codesOnly = ctx != null && ctx.CodesOnly;
            try { return ClassifyEvents(journey, ctx); }
            finally { _codesOnly = previous; }
        }

        static MessageResult ClassifyEvents(ReportBuilder.Journey journey, ResultContext ctx)
        {
            var result = new MessageResult();
            if (journey == null || journey.Events == null || journey.Events.Count == 0) return result;
            ctx = ctx ?? new ResultContext();
            int attached = journey.Attached == null ? 0 : journey.Attached.Count;
            var evs = new List<Ev>(journey.Events.Count + attached);
            Ev before = null;
            for (int i = 0; i < journey.Events.Count; i++) { before = Read(journey.Events[i], i, before); evs.Add(before); }
            for (int i = 0; i < attached; i++) evs.Add(Read(journey.Attached[i], journey.Events.Count + i));
            bool ordered = true;
            for (int i = 1; i < evs.Count && ordered; i++)
            {
                var x = evs[i - 1]; var y = evs[i];
                ordered = x.T < y.T || (x.T == y.T && (x.Rank < y.Rank || (x.Rank == y.Rank && x.Seq < y.Seq)));
            }
            if (!ordered) evs.Sort((a, b) => { int c = a.T.CompareTo(b.T); if (c != 0) return c; c = a.Rank.CompareTo(b.Rank); return c != 0 ? c : a.Seq.CompareTo(b.Seq); });

            foreach (var e in evs)
                if (!Known.Contains(e.Evt) && e.Evt.Length > 0)
                { int n; result.UnknownEvents.TryGetValue(e.Evt, out n); result.UnknownEvents[e.Evt] = n + 1; }

            var journeyServers = new HashSet<string>(StringComparer.Ordinal);
            foreach (var e in evs) if (e.ServerKey.Length > 0) journeyServers.Add(e.ServerKey);
            bool notSure;
            var groups = Split(evs, ctx, journeyServers, out notSure);

            // The sendings, oldest first; only the latest ones keep their recipient results.
            var built = new List<Sending>(groups.Count);
            List<RState> latestStates = null;
            bool contradictory = false, cut = false, dsn = false;
            int first = Math.Max(0, groups.Count - ctx.MaxSendingDetails);
            for (int g = 0; g < groups.Count; g++)
            {
                bool detailed = g >= first;
                List<RState> list;
                var s = BuildSending(groups[g], g + 1, ctx, journeyServers, detailed, out list, ref contradictory, ref cut, ref dsn, result);
                built.Add(s);
                latestStates = list;
            }
            result.Sendings = groups.Count;
            result.SendingsNotListed = first;
            for (int g = first; g < built.Count; g++) result.SendingList.Add(built[g]);

            var latest = built[built.Count - 1];
            foreach (var kv in latest.Counts) if (FamilyOf(kv.Key) != ResultFamily.NotARecipient) result.Recipients += kv.Value;
            PickMessageCode(latest, result);

            // marks
            var marks = MessageMarks.None;
            if (groups.Count > 1) marks |= MessageMarks.SeveralSendings;
            if (groups.Count > 1 && DifferentMessages(built)) marks |= MessageMarks.DifferentMessages;
            if (notSure) marks |= MessageMarks.NotSure;
            if (contradictory) marks |= MessageMarks.ContradictoryEvents;
            if (cut) marks |= MessageMarks.CutInStorage;
            marks |= SystemType(evs, journey);
            string original = null;
            foreach (var e in evs) if (!string.IsNullOrEmpty(e.Reference)) { original = e.Reference; break; }
            if (original != null && (marks & (MessageMarks.NonDeliveryReport | MessageMarks.DelayReport)) != 0) result.ReportOf = original;
            if (ctx.ReportedBy != null) { try { string by = ctx.ReportedBy(journey.MessageId); result.ReportedBy = string.IsNullOrEmpty(by) ? null : by; } catch (Exception) { result.ReportedBy = null; } }
            if (dsn || result.ReportedBy != null) marks |= MessageMarks.HasReport;
            result.Marks = marks;

            // the same identifier read as a Message-ID with a report of its own keeps both rows: linked here, never merged
            result.Headline = _codesOnly ? "" : Headline(latest, latestStates, result, ctx, journey);
            return result;
        }

        static readonly ResultFamily[] FamilyOrder = { ResultFamily.NotDelivered, ResultFamily.Pending, ResultFamily.EndNotVisible, ResultFamily.SentToNextHop, ResultFamily.Delivered, ResultFamily.NotSentByDesign };

        static void PickMessageCode(Sending latest, MessageResult result)
        {
            // Worst family first; inside the family the code the most recipients have, then the lowest code.
            foreach (var family in FamilyOrder)
            {
                bool found = false;
                ResultCode best = ResultCode.Unknown;
                int bestCount = 0;
                foreach (var kv in latest.Counts)
                {
                    if (kv.Value <= 0 || FamilyOf(kv.Key) != family) continue;
                    if (!found || kv.Value > bestCount || (kv.Value == bestCount && (int)kv.Key < (int)best)) { found = true; best = kv.Key; bestCount = kv.Value; }
                }
                if (!found) continue;
                result.Family = family;
                result.Code = best;
                return;
            }
            result.Family = ResultFamily.None;
            result.Code = ResultCode.Unknown;
        }

        // ------------------------------------------------------------------ sendings

        static bool IsSendEvent(Ev e) { return e.Evt == "SEND" || e.Evt == "SENDEXTERNAL"; }

        static bool Collected(string key, ResultContext ctx, HashSet<string> journeyServers)
        {
            if (string.IsNullOrEmpty(key)) return false;
            return journeyServers.Contains(key) || (ctx.Rules != null && ctx.Rules.IsCollected(key));
        }

        static bool CollectedPeer(Ev send, ResultContext ctx, HashSet<string> journeyServers)
        {
            if (Collected(send.PeerKey, ctx, journeyServers)) return true;
            string byIp = MailFlowRules.ServerKey(send.PeerIp);
            return byIp.Length > 0 && Collected(byIp, ctx, journeyServers);
        }

        /// <summary>
        /// Cuts the events of a journey into sendings. The network message identifier decides when the events carry two or more of them (Exchange keeps
        /// it across its own copies and renews it when a message enters again). Without identifiers, a new entry (a mailbox submission, or an SMTP
        /// receipt that is not the hop of a collected server) starts a sending only when every recipient of the previous one had its end; an entry
        /// while recipients are still open is read as one sending, with a doubt mark.
        /// </summary>
        static List<List<Ev>> Split(List<Ev> evs, ResultContext ctx, HashSet<string> journeyServers, out bool notSure)
        {
            notSure = false;
            string firstNet = null;
            int netCount = 0;
            foreach (var e in evs)
            {
                if (e.Network == null) continue;
                if (firstNet == null) { firstNet = e.Network; netCount = 1; }
                else if (netCount == 1 && !string.Equals(firstNet, e.Network, StringComparison.OrdinalIgnoreCase)) { netCount = 2; break; }
            }
            var groups = new List<List<Ev>>();
            if (netCount >= 2)
            {
                var index = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                var byCopy = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                foreach (var e in evs)
                    if (e.Network != null)
                    {
                        if (!index.ContainsKey(e.Network)) { index[e.Network] = groups.Count; groups.Add(new List<Ev>()); }
                        if (e.InternalId != null) byCopy[e.ServerKey + "|" + e.InternalId] = index[e.Network];
                    }
                int current = 0;
                foreach (var e in evs)
                {
                    int g;
                    if (e.Network != null) g = index[e.Network];
                    else if (e.InternalId == null || !byCopy.TryGetValue(e.ServerKey + "|" + e.InternalId, out g)) g = current;
                    groups[g].Add(e);
                    current = Math.Max(current, g);
                }
                // A sending is placed by its first event: the groups are already in the order of their first event.
                groups.RemoveAll(x => x.Count == 0);
                return groups;
            }
            if (netCount == 1)
            {
                groups.Add(evs);
                return groups;
            }

            var open = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var copies = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var sends = evs.Where(IsSendEvent).ToList();
            var currentList = new List<Ev>();
            groups.Add(currentList);
            foreach (var e in evs)
            {
                bool entry = (e.Evt == "SUBMIT" && string.Equals(e.Source, "STOREDRIVER", StringComparison.OrdinalIgnoreCase))
                    || (e.Evt == "RECEIVE" && string.Equals(e.Source, "SMTP", StringComparison.OrdinalIgnoreCase) && !IsHop(e, sends));
                string copy = e.InternalId == null ? null : e.ServerKey + "|" + e.InternalId;
                if (entry && currentList.Count > 0 && (copy == null || !copies.Contains(copy)))
                {
                    if (open.Count == 0) { currentList = new List<Ev>(); groups.Add(currentList); copies.Clear(); }
                    else notSure = true;
                }
                currentList.Add(e);
                if (copy != null) copies.Add(copy);
                switch (e.Evt)
                {
                    case "RECEIVE": case "SUBMIT": case "EXPAND": case "RESOLVE": case "REDIRECT": case "TRANSFER": case "DEFER": case "INITMESSAGECREATED":
                        foreach (var r in e.Rcpts) open.Add(r);
                        break;
                    case "DELIVER": case "DUPLICATEDELIVER": case "FAIL": case "DROP": case "POISONMESSAGE": case "BADMAIL": case "SUBMITFAIL": case "RESUBMITFAIL":
                    case "MODERATORREJECT": case "MODERATIONEXPIRE":
                        foreach (var r in e.Rcpts) open.Remove(r);
                        break;
                    case "SEND": case "SENDEXTERNAL":
                        if (!CollectedPeer(e, ctx, journeyServers)) foreach (var r in e.Rcpts) open.Remove(r);
                        break;
                }
            }
            return groups;
        }

        /// <summary>An SMTP receipt on a server that an earlier SEND of the journey was addressed to: the hop of a message that is already inside.</summary>
        static bool IsHop(Ev receive, List<Ev> sends)
        {
            foreach (var s in sends)
            {
                if (s.ServerKey == receive.ServerKey || s.T > receive.T + 120000) continue;
                string byIp = MailFlowRules.ServerKey(s.PeerIp);
                if (s.PeerKey == receive.ServerKey || byIp == receive.ServerKey
                    || (receive.PeerHost != null && s.PeerKey == MailFlowRules.ServerKey(receive.PeerHost)) || (receive.PeerIp != null && byIp == MailFlowRules.ServerKey(receive.PeerIp))) return true;
            }
            return false;
        }

        static bool DifferentMessages(List<Sending> sendings)
        {
            string sender = null, subject = null;
            long min = long.MaxValue, max = 0;
            foreach (var s in sendings)
            {
                if (!string.IsNullOrEmpty(s.Sender)) { if (sender == null) sender = s.Sender; else if (!string.Equals(sender, s.Sender, StringComparison.OrdinalIgnoreCase)) return true; }
                if (!string.IsNullOrEmpty(s.Subject)) { if (subject == null) subject = s.Subject; else if (!string.Equals(subject.Trim(), s.Subject.Trim(), StringComparison.OrdinalIgnoreCase)) return true; }
                if (s.Size > 0) { min = Math.Min(min, s.Size); max = Math.Max(max, s.Size); }
            }
            return max > 0 && min > 0 && max / 10 > min;
        }

        /// <summary>
        /// A message made by the system, from what its first events say: a journal report (made by the journaling agent), an approval request (made by
        /// the approval agent or application), or a report about another message (a reference to its original, sent by the postmaster).
        /// </summary>
        static MessageMarks SystemType(List<Ev> evs, ReportBuilder.Journey journey)
        {
            var marks = MessageMarks.None;
            foreach (var e in evs)
            {
                // the report is a new message made by an agent or by the routing: its receipt names that agent
                if (e.Context == null || e.Evt != "RECEIVE" || string.Equals(e.Source, "SMTP", StringComparison.OrdinalIgnoreCase) || string.Equals(e.Source, "STOREDRIVER", StringComparison.OrdinalIgnoreCase)) continue;
                if (Has(e.Context, "Journaling")) marks |= MessageMarks.JournalReport;
                else if (Has(e.Context, "Approval")) marks |= MessageMarks.ApprovalRequest;
            }
            var withReference = evs.FirstOrDefault(x => !string.IsNullOrEmpty(x.Reference));
            if (withReference != null)
            {
                string sender = journey.Sender ?? withReference.Sender ?? "";
                bool system = sender.Length == 0 || sender == "<>" || sender.StartsWith("postmaster@", StringComparison.OrdinalIgnoreCase) || sender.StartsWith("mailer-daemon@", StringComparison.OrdinalIgnoreCase);
                if (system)
                {
                    string subject = journey.Subject ?? withReference.Subject ?? "";
                    bool delay = subject.StartsWith("Delayed", StringComparison.OrdinalIgnoreCase) || Has(subject, "(Delay)");
                    marks |= delay ? MessageMarks.DelayReport : MessageMarks.NonDeliveryReport;
                }
            }
            return marks;
        }

        // ------------------------------------------------------------------ one sending

        static Sending BuildSending(List<Ev> evs, int number, ResultContext ctx, HashSet<string> journeyServers, bool detailed, out List<RState> list,
            ref bool contradictory, ref bool cut, ref bool dsn, MessageResult result)
        {
            var byAddress = new Dictionary<string, RState>(StringComparer.OrdinalIgnoreCase);
            var order = new List<RState>();
            var noMember = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var givers = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var confirmed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var sendingServers = new Dictionary<string, long>(StringComparer.Ordinal);
            var rules = new List<RuleSeen>();
            string approvedList = null;
            bool droppedNoRecipient = false;
            var sending = new Sending { Number = number, StartMs = evs.Count == 0 ? 0 : evs[0].T, EndMs = evs.Count == 0 ? 0 : evs[evs.Count - 1].T };
            long expectedCount = 0;

            Func<string, Ev, bool, RState> ensure = (address, ev, member) =>
            {
                RState s;
                if (byAddress.TryGetValue(address, out s)) return s;
                s = new RState { Address = address };
                if (member && approvedList != null && !string.Equals(address, approvedList, StringComparison.OrdinalIgnoreCase)) { s.MemberOf = approvedList; var l = byAddress[approvedList]; l.Members++; }
                byAddress[address] = s; order.Add(s);
                return s;
            };

            foreach (var e in evs)
            {
                long last;
                sendingServers.TryGetValue(e.ServerKey, out last);
                if (e.T >= last) sendingServers[e.ServerKey] = e.T;
                if (sending.Sender == null && !string.IsNullOrEmpty(e.Sender)) sending.Sender = e.Sender;
                if (sending.Subject == null && !string.IsNullOrEmpty(e.Subject)) sending.Subject = e.Subject;
                sending.Size = Math.Max(sending.Size, e.Size);
                expectedCount = Math.Max(expectedCount, e.Count);
                if (e.Cut) cut = true;

                var entries = e.Rcpts.Length > 1 ? ReportBuilder.JourneySummary.SplitEntries(e.Status) : null;
                int n = e.Rcpts.Length;
                switch (e.Evt)
                {
                    case "RECEIVE":
                    case "SUBMIT":
                        for (int k = 0; k < n; k++) { var s = ensure(e.Rcpts[k], e, true); if (s.Terminal == ResultCode.Unknown && !s.Alias) SetKind(s, 1, e); }
                        break;
                    case "TRANSFER":
                    case "RESUBMIT":
                    case "THROTTLE":
                    case "PROCESS":
                    case "PROCESSMEETINGMESSAGE":
                    case "NOTIFYMAPI":
                    case "LOAD":
                    case "SUPPRESSED":
                    case "DUPLICATEEXPAND":
                    case "DUPLICATEREDIRECT":
                        for (int k = 0; k < n; k++) { var s = ensure(e.Rcpts[k], e, true); if (s.Terminal == ResultCode.Unknown && !s.Alias && s.Kind == 0) SetKind(s, 1, e); }
                        break;
                    case "AGENTINFO":
                        if (e.Custom != null)
                            foreach (var seen in ParseRules(e.Custom, e.T))
                            {
                                rules.Add(seen);
                                if (result.RuleIds.Count < 20 && !result.RuleIds.Contains(seen.Id)) result.RuleIds.Add(seen.Id);
                            }                        break;
                    case "DSN":
                        dsn = true;
                        break;
                    case "DELIVER":
                        for (int k = 0; k < n; k++)
                        {
                            var s = ensure(e.Rcpts[k], e, true);
                            string entry = ReportBuilder.JourneySummary.EntryOf(e.Status, entries, k, n);
                            s.FolderName = !_codesOnly && (n == 1 || entries.Count == n) ? FolderOf(e.Status, entries, k, n) : null;
                            SetTerminal(s, ResultCode.DeliveredToMailbox, e);
                        }
                        break;
                    case "DUPLICATEDELIVER":
                        for (int k = 0; k < n; k++) SetTerminal(ensure(e.Rcpts[k], e, true), ResultCode.DuplicateIgnored, e);
                        break;
                    case "FAIL":
                    case "SUBMITFAIL":
                    case "RESUBMITFAIL":
                    case "BADMAIL":
                        for (int k = 0; k < n; k++)
                        {
                            var s = ensure(e.Rcpts[k], e, true);
                            string entry = ReportBuilder.JourneySummary.EntryOf(e.Status, entries, k, n);
                            var code = e.Evt == "FAIL" ? FailureCode(entry, e, ctx, journeyServers) : ResultCode.CouldNotBeDelivered;
                            s.Reason = ReasonText(entry);
                            AttachRule(s, e, rules);
                            SetTerminal(s, code, e);
                        }
                        break;
                    case "POISONMESSAGE":
                        for (int k = 0; k < n; k++) SetTerminal(ensure(e.Rcpts[k], e, true), ResultCode.Poison, e);
                        break;
                    case "DEFER":
                    case "SUBMITDEFER":
                    case "RESUBMITDEFER":
                        sending.Defers++;
                        if (sending.FirstDeferMs == 0) sending.FirstDeferMs = e.T;
                        for (int k = 0; k < n; k++)
                        {
                            var s = ensure(e.Rcpts[k], e, true);
                            s.DeferCount++;
                            if (s.Terminal == ResultCode.Unknown)
                            {
                                SetKind(s, 3, e);
                                s.LastDeferT = e.T;
                                s.DeferReason = ReasonText(ReportBuilder.JourneySummary.EntryOf(e.Status, entries, k, n));
                            }
                        }
                        break;
                    case "SEND":
                    case "SENDEXTERNAL":
                        {
                            List<string> replies = n > 1 ? entries : null;
                            for (int k = 0; k < n; k++)
                            {
                                var s = ensure(e.Rcpts[k], e, true);
                                if (s.Terminal != ResultCode.Unknown) continue;
                                SetKind(s, 2, e);
                                s.Hand = e;
                                s.HandReply = n == 1 ? e.Status?.Replace("'", "") : ReportBuilder.JourneySummary.Entry(replies ?? entries, k, n);
                            }
                        }
                        break;
                    case "EXPAND":
                        for (int k = 0; k < n; k++)
                        {
                            bool known = byAddress.ContainsKey(e.Rcpts[k]);
                            var s = ensure(e.Rcpts[k], e, false);
                            if (!known && e.Related != null && !string.Equals(e.Rcpts[k], e.Related, StringComparison.OrdinalIgnoreCase)) { s.MemberOf = e.Related; }
                            if (s.Terminal == ResultCode.Unknown && !s.Alias && s.Kind == 0) SetKind(s, 1, e);
                        }
                        if (e.Related != null)
                        {
                            var list0 = ensure(e.Related, e, false);
                            list0.IsList = true;
                            if (n > 0) { givers.Add(e.Related); list0.Members += n; } else noMember.Add(e.Related);
                            if (list0.Terminal == ResultCode.Unknown) { list0.Alias = true; list0.AliasCode = ResultCode.ListExpanded; }
                        }
                        break;
                    case "RESOLVE":
                    case "REDIRECT":
                        for (int k = 0; k < n; k++) { var s = ensure(e.Rcpts[k], e, false); if (s.Terminal == ResultCode.Unknown && !s.Alias && s.Kind == 0) SetKind(s, 1, e); }
                        if (e.Related != null && n > 0)
                        {
                            givers.Add(e.Related);
                            RState a;
                            if (byAddress.TryGetValue(e.Related, out a) && a.Terminal == ResultCode.Unknown && !a.Alias && !e.Rcpts.Contains(e.Related, StringComparer.OrdinalIgnoreCase))
                            {
                                a.Alias = true; a.AliasCode = e.Evt == "RESOLVE" ? ResultCode.AddressResolved : ResultCode.Redirected; a.AliasTarget = e.Rcpts[0];
                            }
                        }
                        break;
                    case "DROP":
                        if (n == 0) droppedNoRecipient = true;
                        for (int k = 0; k < n; k++)
                        {
                            var s = ensure(e.Rcpts[k], e, true);
                            string entry = ReportBuilder.JourneySummary.EntryOf(e.Status, entries, k, n);
                            bool expansion = entry != null ? ReportBuilder.JourneySummary.IsExpansion(entry) : s.Alias && s.AliasCode == ResultCode.ListExpanded;
                            if (expansion)
                            {
                                confirmed.Add(e.Rcpts[k]);
                                s.IsList = true;
                                if (s.Terminal == ResultCode.Unknown || s.Terminal == ResultCode.DeletedByRuleOrAgent) { s.Terminal = ResultCode.Unknown; s.Alias = true; s.AliasCode = ResultCode.ListExpanded; }
                            }
                            else if (ReportBuilder.JourneySummary.IsSuppression(entry))
                            {
                                s.Reason = SuppressionReason(entry);
                                SetTerminal(s, ResultCode.SuppressedByDesign, e);
                            }
                            else
                            {
                                AttachRule(s, e, rules);
                                s.Reason = ReasonText(entry);
                                SetTerminal(s, ResultCode.DeletedByRuleOrAgent, e);
                            }
                        }
                        break;
                    case "INITMESSAGECREATED":
                        {
                            var targets = n > 0 ? e.Rcpts : (e.Related != null ? new[] { e.Related } : new string[0]);
                            foreach (var t in targets) { var s = ensure(t, e, false); if (s.Terminal == ResultCode.Unknown) SetKind(s, 4, e); }
                        }
                        break;
                    case "MODERATORAPPROVE":
                        {
                            string list0 = n > 0 ? e.Rcpts[0] : e.Related;
                            if (list0 != null)
                            {
                                var s = ensure(list0, e, false);
                                if (s.Terminal == ResultCode.Unknown) SetKind(s, 1, e);
                                s.IsList = true;
                                approvedList = list0;
                            }
                        }
                        break;
                    case "MODERATORREJECT":
                    case "MODERATIONEXPIRE":
                    case "MODERATORSALLNDR":
                        {
                            var targets = n > 0 ? e.Rcpts : (e.Related != null ? new[] { e.Related } : new string[0]);
                            foreach (var t in targets) SetTerminal(ensure(t, e, false), e.Evt == "MODERATORREJECT" ? ResultCode.ModeratorRejected : ResultCode.ModerationExpired, e);
                        }
                        break;
                    default:
                        break;   // an event the model does not know, or one that never decides: counted by the caller, no recipient
                }
            }

            // A list that no event gives a member for, and that a DROP confirms was expanded, has no member: nobody receives the message.
            foreach (var d in noMember)
            {
                RState s;
                if (!givers.Contains(d) && confirmed.Contains(d) && byAddress.TryGetValue(d, out s) && s.Alias && s.AliasCode == ResultCode.ListExpanded && s.Members == 0)
                { s.Alias = false; s.Terminal = ResultCode.SuppressedByDesign; s.Reason = "The distribution list has no member"; s.TerminalT = Math.Max(s.TerminalT, s.KindT); }
            }
            // A moderated list whose approval was followed by recipients that no one named before is the list of those members.
            foreach (var s in order)
                if (s.IsList && s.Members > 0 && s.Terminal == ResultCode.Unknown && !s.Alias) { s.Alias = true; s.AliasCode = ResultCode.ListExpanded; }

            if (order.Count == 0)
            {
                // No recipient is named by any event: the message is read once, with the server that saw it last.
                var ghost = new RState { Address = null };
                var lastEv = evs[evs.Count - 1];
                if (droppedNoRecipient) { ghost.Terminal = ResultCode.DeletedByRuleOrAgent; ghost.TerminalT = lastEv.T; ghost.TerminalServer = lastEv.Server; }
                else { ghost.Kind = 1; ghost.KindT = lastEv.T; ghost.KindServer = lastEv.Server; }
                order.Add(ghost);
            }

            // result of each recipient
            Dictionary<string, List<RecipientResult>> rolled = null;
            bool hasList = false;
            var all = new List<RecipientResult>(order.Count);
            foreach (var s in order)
            {
                var r = Resolve(s, ctx, journeyServers, sendingServers, sending, evs, rules);
                all.Add(r);
                if (r.Code == ResultCode.ListExpanded) hasList = true;
                if (r.MemberOf != null && r.Counted)
                {
                    List<RecipientResult> members;
                    if (rolled == null) rolled = new Dictionary<string, List<RecipientResult>>(StringComparer.OrdinalIgnoreCase);
                    if (!rolled.TryGetValue(r.MemberOf, out members)) { members = new List<RecipientResult>(); rolled[r.MemberOf] = members; }
                    members.Add(r);
                }
            }
            if (hasList)
                foreach (var r in all)
                {
                    if (r.Code == ResultCode.ListExpanded)
                    {
                        List<RecipientResult> members = null;
                        if (rolled != null) rolled.TryGetValue(r.Address ?? "", out members);
                        var source = order.First(x => string.Equals(x.Address, r.Address, StringComparison.OrdinalIgnoreCase));
                        r.Detail = ListLine(members, source.Members, ctx);
                    }
                }
            int counted = 0;
            foreach (var r in all)
            {
                if (r.Counted) { int c; sending.Counts.TryGetValue(r.Code, out c); sending.Counts[r.Code] = c + 1; counted++; }
            }
            // the recipient lines: the lists, then everything that is not delivered, then the delivered ones, up to the cap, in the order the recipients were first seen
            if (detailed)
            {
                sending.All = all;
                int cap = ctx.MaxRecipientResults;
                if (all.Count <= cap) sending.Recipients.AddRange(all);
                else
                {
                    int listed = 0;
                    foreach (var r in all.Where(x => !x.Counted)) sending.Recipients.Add(r);
                    foreach (var r in all.Where(x => x.Counted && FamilyOf(x.Code) != ResultFamily.Delivered)) { if (listed < cap) { sending.Recipients.Add(r); listed++; } else sending.Omitted++; }
                    foreach (var r in all.Where(x => x.Counted && FamilyOf(x.Code) == ResultFamily.Delivered)) { if (listed < cap) { sending.Recipients.Add(r); listed++; } else sending.Omitted++; }
                    var firstSeen = new Dictionary<RecipientResult, int>();
                    for (int i = 0; i < all.Count; i++) firstSeen[all[i]] = i;
                    sending.Recipients.Sort((x, y) => firstSeen[x].CompareTo(firstSeen[y]));
                }
            }
            else
            {
                sending.Omitted = counted;
            }            list = order;
            sending.EndMs = evs[evs.Count - 1].T;
            if (cut && sending.Counts.Count > 0 && expectedCount > sending.Counts.Where(kv => FamilyOf(kv.Key) != ResultFamily.NotARecipient).Sum(kv => kv.Value) && sending.Counts.Count(kv => kv.Value > 0) == 1)
            {
                var only = sending.Counts.First();
                sending.Counts[only.Key] = (int)expectedCount;
            }
            foreach (var s in order) if (s.Contradictory) contradictory = true;
            return sending;
        }

        static void SetKind(RState s, int kind, Ev e)
        {
            s.Kind = kind; s.KindT = e.T; s.KindServer = e.Server;
        }

        /// <summary>
        /// A terminal event closes the recipient. A later terminal event of another kind replaces it and marks the recipient as contradictory; a
        /// duplicate delivery after a delivery is not a contradiction (Safety Net, a resubmission).
        /// </summary>
        static void SetTerminal(RState s, ResultCode code, Ev e)
        {
            if (s.Terminal != ResultCode.Unknown && s.Terminal != code)
            {
                bool duplicate = (s.Terminal == ResultCode.DeliveredToMailbox && code == ResultCode.DuplicateIgnored);
                bool other = (s.Terminal == ResultCode.DuplicateIgnored && code == ResultCode.DeliveredToMailbox);
                if (duplicate) return;
                if (!other) s.Contradictory = true;
            }
            s.Terminal = code; s.TerminalT = e.T; s.TerminalServer = e.Server; s.TerminalEv = e;
            if (s.Alias) { s.Alias = false; }
        }

        static void AttachRule(RState s, Ev e, List<RuleSeen> rules)
        {
            // The rule that acted on this message at this instant or just before it: among the rules of the last agent events, one that rejects or deletes
            // wins; a rule in audit mode did not act.
            RuleSeen found = null;
            bool decisive = false;
            foreach (var r in rules)
            {
                if (r.T > e.T || e.T - r.T > 60000 || string.Equals(r.Mode, "Audit", StringComparison.OrdinalIgnoreCase)) continue;
                bool kills = string.Equals(r.Action, "RejectMessage", StringComparison.OrdinalIgnoreCase) || string.Equals(r.Action, "DeleteMessage", StringComparison.OrdinalIgnoreCase);
                if (kills || !decisive) { found = r; decisive = kills; }
            }
            if (found != null) { s.RuleId = found.Id; s.RuleAction = found.Action; }
        }
        static string SuppressionReason(string entry)
        {
            if (entry == null) return "Recipient suppressed by Exchange";
            if (entry.Contains("RESOLVER.OOF.IntToExt") || entry.Contains("RESOLVER.MSGTYPE.AR")) return "Automatic reply not sent outside the organization";
            if (entry.Contains("RESOLVER.MSGTYPE.AF")) return "Automatic forward not sent outside the organization";
            return "Recipient suppressed by Exchange";
        }

        static string FolderOf(string status, List<string> entries, int k, int n)
        {
            if (string.IsNullOrEmpty(status)) return null;
            var m = FolderRx.Match(status);
            if (m.Success)
            {
                string name = m.Groups[1].Value;
                if (name == "Inbox") return null;
                switch (name)
                {
                    case "DeletedItems": return "Deleted Items";
                    case "JunkEmail": return "Junk Email";
                    case "SentItems": return "Sent Items";
                    default: return Regex.Replace(name, "([a-z])([A-Z])", "$1 $2");
                }
            }
            if (n != 1) return null;
            // a lone recipient owns the whole text: an item id, a time or a transport status is not a folder
            string text = status.Replace("'", "").Trim().TrimEnd(';').Trim();
            if (text.Length == 0 || text.Contains(';') || ItemIdRx.IsMatch(text) || IsoTimeRx.IsMatch(text) || TransportTextRx.IsMatch(text) || text.StartsWith("ClientSubmitTime:", StringComparison.Ordinal)) return null;
            return Identity.Cap(text, 80);
        }

        static ResultCode FailureCode(string text, Ev e, ResultContext ctx, HashSet<string> journeyServers)
        {
            string t = text ?? "";
            if (Has(t, "RESOLVER.RST.") || Has(t, "5.7.133")) return ResultCode.NotAllowed;
            if (Has(t, "RESOLVER.ADR.RecipientNotFound") || Has(t, "RESOLVER.ADR.ExRecipNotFound")) return ResultCode.RecipientNotFound;
            if (Has(t, "TRANSPORT.RULES")) return ResultCode.RejectedByTransportRule;
            if (Has(t, "QuotaExceeded") || Has(t, "mailbox full") || Regex.IsMatch(t, @"\b5\.2\.2\b", RegexOptions.CultureInvariant)) return ResultCode.MailboxFull;
            if (Has(t, "QUEUE.Expired") || Regex.IsMatch(t, @"\b4\.4\.7\b", RegexOptions.CultureInvariant)) return ResultCode.Expired;
            if (Regex.IsMatch(t, @"\b(5\.2\.3|5\.3\.4)\b", RegexOptions.CultureInvariant) || Has(t, "SizeLimit")) return ResultCode.NotAllowed;
            // an answer of the next host: an outbound connector, a host that is not a server of the organization, a permanent refusal
            if (string.Equals(e.Source, "SMTP", StringComparison.OrdinalIgnoreCase) && e.Connector != null && t.TrimStart().StartsWith("5", StringComparison.Ordinal)
                && !CollectedPeer(e, ctx, journeyServers) && e.PeerKey.Length > 0)
                return ResultCode.RejectedByDestination;
            return ResultCode.CouldNotBeDelivered;
        }

        static string NotAllowedReason(string text)
        {
            if (Has(text, "RecipSizeLimit") || Has(text, "SizeLimit") || Regex.IsMatch(text ?? "", @"\b(5\.2\.3|5\.3\.4)\b", RegexOptions.CultureInvariant)) return "the message is too large";
            if (Has(text, "5.7.133") || Has(text, "NotAuthenticated") || Has(text, "AuthRequired") || Has(text, "authentication required")) return "this recipient accepts only signed-in senders";
            return "the sender may not send to this recipient";
        }

        // ------------------------------------------------------------------ the result of one recipient

        static long EndOf(ResultContext ctx, string server)
        {
            long end = 0;
            if (ctx.EndOfLogsOf != null && !string.IsNullOrEmpty(server)) { try { end = ctx.EndOfLogsOf(server); } catch (Exception) { end = 0; } }
            return end > 0 ? end : ctx.EndOfLogsMs;
        }

        static RecipientResult Resolve(RState s, ResultContext ctx, HashSet<string> journeyServers, Dictionary<string, long> sendingServers, Sending sending, List<Ev> evs, List<RuleSeen> rules)
        {
            var r = new RecipientResult { Address = s.Address, MemberOf = s.MemberOf };
            if (!s.Alias && s.Terminal == ResultCode.DeliveredToMailbox && s.FolderName == null)
            {
                r.Code = s.Terminal; r.TimeMs = s.TerminalT; r.Where = s.TerminalServer; r.Detail = DeliveredText;
                return r;
            }
            if (s.Alias)
            {
                r.Code = s.AliasCode; r.TimeMs = s.KindT;
                if (_codesOnly) return r;
                var words = new Dictionary<string, string>(StringComparer.Ordinal);
                words["n"] = s.Members.ToString(CultureInfo.InvariantCulture);
                words["address"] = s.AliasTarget;
                r.Detail = Detail(r.Code, words);
                return r;
            }
            if (s.Terminal != ResultCode.Unknown && _codesOnly)
            {
                r.Code = s.Terminal; r.TimeMs = s.TerminalT; r.Where = s.TerminalServer;
                return r;
            }
            var v = new Dictionary<string, string>(StringComparer.Ordinal);
            if (s.Terminal != ResultCode.Unknown)
            {
                r.Code = s.Terminal; r.TimeMs = s.TerminalT; r.Where = s.TerminalServer;
                r.Reason = s.Reason;
                v["folder"] = s.FolderName;
                v["text"] = s.Reason;
                v["server"] = s.TerminalServer;
                v["host"] = null;
                if (s.Terminal == ResultCode.RejectedByDestination) { /* the host that answered: the last hand-off of the recipient */ }
                if (s.Terminal == ResultCode.RejectedByTransportRule || s.Terminal == ResultCode.DeletedByRuleOrAgent) RuleWords(s, ctx, v);
                if (s.Terminal == ResultCode.NotAllowed) v["reason"] = NotAllowedReason(s.Reason);
                if (s.Terminal == ResultCode.SuppressedByDesign) v["reason"] = s.Reason ?? "Recipient suppressed by Exchange";
                if (s.Terminal == ResultCode.Expired) v["duration"] = Span(s.TerminalT - sending.StartMs);
                if (s.Terminal == ResultCode.RejectedByDestination)
                {
                    v["host"] = s.TerminalEv == null ? null : (s.TerminalEv.PeerHost ?? s.TerminalEv.PeerIp);
                }
                r.Detail = Detail(s.Terminal, v);
                string ruleId;
                if (s.Terminal == ResultCode.RejectedByTransportRule && string.IsNullOrEmpty(s.Reason) && !v.ContainsKey("rule") && v.TryGetValue("identifier", out ruleId) && !string.IsNullOrEmpty(ruleId))
                    r.Detail = DirectoryText.UnknownRule(ruleId);
                if (s.Terminal == ResultCode.RejectedByTransportRule || s.Terminal == ResultCode.DeletedByRuleOrAgent) { string add = RuleAddition(s, ctx); if (add != null) r.Detail += " " + add; }
                return r;
            }

            long end = EndOf(ctx, s.KindServer);
            // Kinds: a hand-off is qualified here, when every server of the journey is known.
            int kind = s.Kind; long kindT = s.KindT; string kindServer = s.KindServer;
            if (kind == 2 && s.Hand != null)
            {
                var hand = s.Hand;
                string peer = hand.PeerKey, byIp = MailFlowRules.ServerKey(hand.PeerIp);
                string peerServer = null;
                long peerLast = 0;
                foreach (var kv in sendingServers)
                    if ((kv.Key == peer || kv.Key == byIp) && kv.Value >= hand.T - 120000 && kv.Key != hand.ServerKey) { peerServer = kv.Key; peerLast = kv.Value; }
                if (peerServer != null)
                {
                    // the journey goes on there: what that server logged last is the state
                    var there = evs.LastOrDefault(x => x.ServerKey == peerServer && x.T >= hand.T - 120000);
                    kind = 1; kindT = peerLast; kindServer = there == null ? peerServer : there.Server;
                    end = EndOf(ctx, kindServer);
                }
                else
                {
                    bool collected = CollectedPeer(hand, ctx, journeyServers);
                    string host = hand.PeerHost ?? hand.PeerIp;
                    v["host"] = host; v["connector"] = hand.Connector; v["server"] = host;
                    r.TimeMs = hand.T; r.Where = host;
                    if (collected) { r.Code = ResultCode.CollectedServerNoEvent; r.Detail = Detail(r.Code, v); return r; }
                    var directory = ctx.Directory;
                    Func<string, bool> isEdge = ctx.IsEdge ?? (directory == null ? (Func<string, bool>)null : directory.IsEdge);
                    bool edge;
                    lock (ctx.Sync)
                    {
                        edge = isEdge != null && ((hand.PeerHost != null && isEdge(hand.PeerHost)) || (hand.PeerIp != null && isEdge(hand.PeerIp)));
                        if (hand.Connector != null && ctx.Directory != null) ctx.Directory.NoteSeen("connector", hand.Connector);
                    }
                    if (edge)
                    {
                        r.Code = ResultCode.NextHopEdge;
                        bool edgeReport = false;
                        if (ctx.EdgeReportExists != null) { try { edgeReport = ctx.EdgeReportExists(host); } catch (Exception) { edgeReport = false; } }
                        v["edgeReport"] = edgeReport ? EdgeReport : null;
                    }
                    else if (hand.Connector != null && HybridRx.IsMatch(hand.Connector)) r.Code = ResultCode.NextHopExchangeOnline;
                    else if (ProvenOutside(s, hand, ctx, journeyServers)) r.Code = ResultCode.NextHopOutside;
                    else
                    {
                        r.Code = ResultCode.NextHop;
                        if (ctx.Rules != null && ctx.Rules.IsForeign(s.Address)) v["hint"] = HintForeignDomain;
                    }
                    r.Detail = Detail(r.Code, v);
                    if (_codesOnly) return r;
                    string add = ConnectorAddition(hand.Connector, ctx);
                    if (add != null) r.Detail += " " + add;
                    if (!edge && ctx.EdgeAsOf != null)
                    {
                        long asOf = 0;
                        try { asOf = hand.PeerHost != null ? ctx.EdgeAsOf(hand.PeerHost) : 0; if (asOf <= 0 && hand.PeerIp != null) asOf = ctx.EdgeAsOf(hand.PeerIp); } catch (Exception) { asOf = 0; }
                        if (asOf > 0) r.Detail += " " + Fill(EdgeAsKnown, new Dictionary<string, string> { { "date", Time(asOf, ctx).Split(' ')[0] } });
                    }
                    return r;
                }
            }

            r.TimeMs = kindT; r.Where = kindServer;
            v["server"] = kindServer;
            v["end"] = Time(end, ctx);
            // A message that waited longer than the expiry time is not pending any more: nothing later is in the logs.
            bool expired = end > 0 && ctx.ExpiryMs > 0 && end - sending.StartMs > ctx.ExpiryMs;
            switch (kind)
            {
                case 3:
                    if (expired) { r.Code = ResultCode.ReceivedNoLaterEvent; break; }
                    r.Code = ResultCode.DelayedInQueue;
                    v["lastTry"] = Time(s.LastDeferT, ctx);
                    v["reason"] = s.DeferReason;
                    if (end <= 0) v["end"] = Time(s.LastDeferT, ctx);
                    r.Reason = s.DeferReason;
                    break;
                case 4:
                    r.Code = expired ? ResultCode.ReceivedNoLaterEvent : ResultCode.AwaitingModeration;
                    if (end <= 0) v["end"] = Time(kindT, ctx);
                    break;
                case 1:
                    if (end > 0 && !expired && end - kindT <= ctx.InProgressMs)
                    {
                        r.Code = ResultCode.InProgress;
                        v["minutes"] = Math.Max(0, (end - kindT) / 60000).ToString(CultureInfo.InvariantCulture);
                    }
                    else r.Code = ResultCode.ReceivedNoLaterEvent;
                    break;
                default:
                    r.Code = ResultCode.ReceivedNoLaterEvent;
                    break;
            }
            r.Detail = Detail(r.Code, v);
            return r;
        }

        static bool ProvenOutside(RState s, Ev hand, ResultContext ctx, HashSet<string> journeyServers)
        {
            var rules = ctx.Rules;
            if (rules == null || !rules.Active || hand.Evt != "SENDEXTERNAL" || string.IsNullOrEmpty(hand.PeerKey)) return false;
            if (rules.IsInternalConnector(hand.Connector)) return false;
            if (!MailFlowRules.Accepted(s.HandReply)) return false;
            return rules.IsForeign(s.Address) && !Collected(hand.PeerKey, ctx, journeyServers);
        }

        static void RuleWords(RState s, ResultContext ctx, Dictionary<string, string> v)
        {
            if (s.RuleId == null) return;
            string name = null; long asOf = 0; bool current = false;
            bool known = false;
            lock (ctx.Sync)
            {
                if (ctx.Directory != null) ctx.Directory.NoteSeen("rule", s.RuleId);
                known = ctx.Directory != null && ctx.Directory.TryRule(s.RuleId, out name, out asOf, out current) && !string.IsNullOrEmpty(name);
            }
            if (known) v["rule"] = name;
            else v["identifier"] = s.RuleId;
        }

        static string RuleAddition(RState s, ResultContext ctx)
        {
            if (s.RuleId == null || ctx.Directory == null) return null;
            string name = null; long asOf = 0; bool current = false;
            bool found;
            lock (ctx.Sync) found = ctx.Directory.TryRule(s.RuleId, out name, out asOf, out current);
            if (found && !current && !string.IsNullOrEmpty(name))
                return DirectoryText.AsKnownOn(DirectoryKinds.TransportRule, name, asOf);
            return null;
        }

        static string ConnectorAddition(string connector, ResultContext ctx)
        {
            if (connector == null || ctx.Directory == null) return null;
            DirectoryConnector c = null;
            bool has;
            lock (ctx.Sync) has = ctx.Directory.LastSnapshotMs > 0 && ctx.Directory.TrySendConnector(connector, out c);
            if (!has) return null;
            lock (ctx.Sync) ctx.Directory.TrySendConnector(connector, out c);
            if (c != null && !c.Current)
                return DirectoryText.AsKnownOn(DirectoryKinds.SendConnector, c.Name ?? connector, c.AsOfMs);
            return null;
        }

        // ------------------------------------------------------------------ the sentences of a message

        static string ListLine(List<RecipientResult> members, int named, ResultContext ctx)
        {
            int n = members == null ? 0 : members.Count;
            if (n == 0)
                return Fill(Texts[ResultCode.ListExpanded], new Dictionary<string, string> { { "n", named.ToString(CultureInfo.InvariantCulture) } });
            int delivered = members.Count(x => FamilyOf(x.Code) == ResultFamily.Delivered);
            if (delivered == n) return "Delivered to its " + n.ToString(CultureInfo.InvariantCulture) + " members.";
            var others = members.Where(x => FamilyOf(x.Code) != ResultFamily.Delivered).ToList();
            var codeCounts = others.GroupBy(x => x.Code).Select(g => new KeyValuePair<ResultCode, int>(g.Key, g.Count())).OrderByDescending(kv => kv.Value).ThenBy(kv => (int)kv.Key).ToList();
            string reasons = ReasonList(codeCounts, others.Count, delivered == 0, others.FirstOrDefault()?.Where);
            if (delivered > 0)
                return "Delivered to " + delivered.ToString(CultureInfo.InvariantCulture) + " of " + n.ToString(CultureInfo.InvariantCulture) + " members" + (reasons.Length > 0 ? ": " + reasons : "") + ".";
            return FamilyWord(FamilyOf(others[0].Code), true) + " for its " + n.ToString(CultureInfo.InvariantCulture) + " members" + (reasons.Length > 0 ? ": " + reasons : "") + ".";
        }

        static string FamilyWord(ResultFamily f, bool capital)
        {
            string w;
            switch (f)
            {
                case ResultFamily.Delivered: w = "delivered"; break;
                case ResultFamily.SentToNextHop: w = "sent to next hop"; break;
                case ResultFamily.EndNotVisible: w = "with no later event"; break;
                case ResultFamily.Pending: w = "pending"; break;
                case ResultFamily.NotDelivered: w = "not delivered"; break;
                case ResultFamily.NotSentByDesign: w = "not sent, by design"; break;
                default: w = "unknown"; break;
            }
            return capital ? char.ToUpperInvariant(w[0]) + w.Substring(1) : w;
        }

        /// <summary>The reasons of a family inside a headline: one reason alone has no count, several have one each.</summary>
        static string ReasonList(List<KeyValuePair<ResultCode, int>> codes, int total, bool omitCountWhenOne, string server)
        {
            var parts = new List<string>();
            codes = codes.OrderByDescending(x => x.Value).ThenBy(x => (int)x.Key).ToList();
            foreach (var kv in codes)
            {
                string[] words;
                if (!Reasons.TryGetValue(kv.Key, out words)) continue;
                string w = (kv.Value == 1 ? words[0] : words[1]).Replace("{server}", server ?? "a server").Replace("{reason}", "see each recipient");
                if (kv.Key == ResultCode.SuppressedByDesign) w = "see each recipient";
                parts.Add(codes.Count == 1 && omitCountWhenOne ? w : kv.Value.ToString(CultureInfo.InvariantCulture) + " " + w);
            }
            return string.Join(", ", parts);
        }

        static string Headline(Sending latest, List<RState> states, MessageResult result, ResultContext ctx, ReportBuilder.Journey journey)
        {
            if (latest.Counts.Count == 1 && result.Sendings == 1 && latest.Defers == 0)
            {
                foreach (var kv in latest.Counts)
                {
                    if (FamilyOf(kv.Key) == ResultFamily.NotARecipient || kv.Value <= 0) break;
                    string where = null;
                    if (FamilyOf(kv.Key) == ResultFamily.Pending) foreach (var x in states) if (x.KindServer != null) { where = x.KindServer; break; }
                    return OneResult(kv.Key, kv.Value, where, ctx);
                }
            }
            var counted = latest.Counts.Where(kv => FamilyOf(kv.Key) != ResultFamily.NotARecipient && kv.Value > 0).ToList();
            int total = counted.Sum(kv => kv.Value);
            string text;
            if (total == 0) text = "";
            else
            {
                var order = new[] { ResultFamily.NotDelivered, ResultFamily.Pending, ResultFamily.EndNotVisible, ResultFamily.SentToNextHop, ResultFamily.Delivered, ResultFamily.NotSentByDesign };
                var families = order.Select(f => new { F = f, Codes = counted.Where(kv => FamilyOf(kv.Key) == f).OrderBy(kv => (int)kv.Key).ToList() }).Where(x => x.Codes.Count > 0).ToList();
                var lead = families[0];
                int k = lead.Codes.Sum(kv => kv.Value);
                string server = null;
                if (lead.F == ResultFamily.Pending)
                {
                    var one = states.FirstOrDefault(x => x.KindServer != null);
                    server = one == null ? null : one.KindServer;
                }
                bool delayedThenDelivered = families.Count == 1 && lead.F == ResultFamily.Delivered && latest.Defers > 0;
                if (delayedThenDelivered)
                {
                    long deliveredAt = states.Where(x => x.Terminal == ResultCode.DeliveredToMailbox).Select(x => x.TerminalT).DefaultIfEmpty(latest.EndMs).Max();
                    text = "Delivered after a delay of " + Span(deliveredAt - latest.StartMs) + " (" + Plural(latest.Defers, "retry", "retries") + ").";
                }
                else if (families.Count == 1 && lead.Codes.Count == 1)
                    text = OneResult(lead.Codes[0].Key, k, server, ctx);
                else
                {
                    string of = k.ToString(CultureInfo.InvariantCulture) + " of " + total.ToString(CultureInfo.InvariantCulture);
                    string reasons = lead.F == ResultFamily.NotDelivered || lead.F == ResultFamily.Pending
                        ? ReasonList(lead.Codes, k, true, server) : "";
                    switch (lead.F)
                    {
                        case ResultFamily.Delivered: text = "Delivered to " + of; break;
                        case ResultFamily.NotDelivered: text = "Not delivered to " + of; break;
                        case ResultFamily.Pending: text = "Pending for " + of; break;
                        case ResultFamily.EndNotVisible: text = "No later event for " + of; break;
                        case ResultFamily.SentToNextHop: text = "Sent to next hop for " + of; break;
                        default: text = "Not sent, by design, for " + of; break;
                    }
                    if (reasons.Length > 0) text += ": " + reasons;
                    if (lead.F == ResultFamily.Pending && reasons.Length > 0) text += " at the end of the logs";
                    text += ".";
                    var rest = families.Skip(1).OrderByDescending(x => x.Codes.Sum(kv => kv.Value)).Select(x => x.Codes.Sum(kv => kv.Value).ToString(CultureInfo.InvariantCulture) + " " + FamilyWord(x.F, false)).ToList();
                    if (rest.Count > 0) text += " " + char.ToUpperInvariant(rest[0][0]) + rest[0].Substring(1) + (rest.Count > 1 ? ", " + string.Join(", ", rest.Skip(1)) : "") + ".";
                }
            }
            if (result.Sendings > 1)
                text = (text.Length > 0 ? text + " " : "") + "Sent " + result.Sendings.ToString(CultureInfo.InvariantCulture) + " times with this identifier: the latest sending is shown.";
            return text;
        }

        static string OneResult(ResultCode code, int n, string server, ResultContext ctx)
        {
            string count = n.ToString(CultureInfo.InvariantCulture);
            switch (FamilyOf(code))
            {
                case ResultFamily.Delivered:
                    return (code == ResultCode.DuplicateIgnored ? "Already delivered to " : "Delivered to ") + Plural(n, "mailbox", "mailboxes") + ".";
                case ResultFamily.SentToNextHop: return Label(code) + " for " + Plural(n, "recipient", "recipients") + ".";
                case ResultFamily.EndNotVisible: return "No later event for " + Plural(n, "recipient", "recipients") + ".";
                case ResultFamily.Pending:
                    {
                        string[] words;
                        Reasons.TryGetValue(code, out words);
                        string reason = words == null ? "" : words[0].Replace("{server}", server ?? "a server");
                        return "Pending for " + count + " of " + count + ": " + reason + " at the end of the logs.";
                    }
                case ResultFamily.NotDelivered:
                    {
                        string[] words;
                        Reasons.TryGetValue(code, out words);
                        return "Not delivered to " + Plural(n, "recipient", "recipients") + (words == null ? "" : ": " + (n == 1 ? words[0] : words[1])) + ".";
                    }
                case ResultFamily.NotSentByDesign: return n == 1 ? "Not sent, by design." : "Not sent, by design, for " + Plural(n, "recipient", "recipients") + ".";
                default: return "";
            }
        }

        // ------------------------------------------------------------------ mail refused during the SMTP conversation

        /// <summary>
        /// The result of mail that was refused during the SMTP conversation, from the status and the answer of the transaction (no Message-ID, no
        /// tracking event): refused, asked to try again later, or left before the data.
        /// </summary>
        internal static MessageResult ClassifySmtp(string status, string response)
        {
            ResultCode code = string.Equals(status, "Rejected", StringComparison.OrdinalIgnoreCase) ? ResultCode.SmtpRejected
                : string.Equals(status, "Deferred", StringComparison.OrdinalIgnoreCase) ? ResultCode.SmtpRetryAsked : ResultCode.SmtpNotCompleted;
            string text = Identity.Cap((response ?? "").Replace("\"", "'").Trim(), 300);
            var v = new Dictionary<string, string> { { "text", text } };
            var r = new MessageResult { Family = FamilyOf(code), Code = code, Recipients = 1 };
            r.Headline = Detail(code, v);
            var sending = new Sending { Number = 1 };
            sending.Counts[code] = 1;
            sending.Recipients.Add(new RecipientResult { Code = code, Detail = r.Headline, Reason = text.Length == 0 ? null : text });
            r.SendingList.Add(sending);
            return r;
        }

        // ------------------------------------------------------------------ the cells of the report

        /// <summary>The marks as the names of their flags, "SeveralSendings, NotSure"; empty when there is none.</summary>
        internal static string MarkNames(MessageMarks marks)
        {
            if (marks == MessageMarks.None) return "";
            return string.Join(", ", Enum.GetValues(typeof(MessageMarks)).Cast<MessageMarks>().Where(m => m != MessageMarks.None && (marks & m) == m).Select(m => m.ToString()));
        }

        /// <summary>
        /// The recipient lines of the latest sending as JSON, for the column "Recipient results": [{"address", "code" (number), "detail" (left out when it is the standard sentence of the code), "when" (seconds on the
        /// report's clock), "where" (server), "memberOf" (list)}]; the keys without a value are left out. At most the lines the sending lists. The pill is the one of
        /// the code (ResultModel.Label), the sending is the latest.
        /// </summary>
        internal static string RecipientJson(MessageResult result, Func<long, object> local)
        {
            if (result.SendingList.Count == 0) return "[]";
            var list = result.SendingList[result.SendingList.Count - 1].Recipients;
            var sb = new StringBuilder(32 + list.Count * 120);
            sb.Append('[');
            for (int i = 0; i < list.Count; i++)
            {
                var r = list[i];
                if (i > 0) sb.Append(',');
                sb.Append('{');
                if (r.Address != null) { sb.Append("\"address\":"); Quote(sb, r.Address); sb.Append(','); }
                sb.Append("\"code\":").Append((int)r.Code);
                if (!string.IsNullOrEmpty(r.Detail) && !IsStandardSentence(r.Code, r.Detail)) { sb.Append(",\"detail\":"); Quote(sb, r.Detail); }
                if (r.TimeMs > 0) sb.Append(",\"when\":").Append(Convert.ToInt64(local(r.TimeMs), CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture));
                if (!string.IsNullOrEmpty(r.Where)) { sb.Append(",\"where\":"); Quote(sb, r.Where); }
                if (!string.IsNullOrEmpty(r.MemberOf)) { sb.Append(",\"memberOf\":"); Quote(sb, r.MemberOf); }
                sb.Append('}');
            }
            return sb.Append(']').ToString();
        }

        // The sentence of a code that has no variable part is the one of Report.reasons.json (results.details): it is not repeated for every recipient.
        static bool IsStandardSentence(ResultCode code, string detail)
        {
            if (code == ResultCode.DeliveredToMailbox) return string.Equals(detail, DeliveredText, StringComparison.Ordinal);
            string template;
            return Texts.TryGetValue(code, out template) && template.IndexOf('{') < 0 && template.IndexOf('[') < 0 && string.Equals(template, detail, StringComparison.Ordinal);
        }

        // A JSON string: quotes, backslash and control characters escaped, '<' and '>' and '&' as \u00XX so that the text can sit in a page.
        static void Quote(StringBuilder sb, string text)
        {
            sb.Append('"');
            foreach (char c in text)
            {
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default:
                        if (c < 0x20 || c == '<' || c == '>' || c == '&' || c == '\u2028' || c == '\u2029') sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        else sb.Append(c);
                        break;
                }
            }
            sb.Append('"');
        }
    }

    /// <summary>
    /// What the logs prove about the edge of the organization, for the "Sent to external" status of a recipient: the accepted domains learnt
    /// from the tracking events (metadata mailflow_accepted_domains), and the rules the rows were written with (metadata mailflow_rules): the
    /// Send connectors that stay inside (defaults and Collection.InternalConnectors), the domains configured as ours (Collection.InternalDomains),
    /// the servers whose logs are collected (their names, and the addresses the logs show for them) and whether the set of learnt domains is
    /// full. Every reader of the message status (collection, report, Serve, verification) reads the same stored rules, so a recomputation gives
    /// the stored row. External false: no recipient is ever sent to external (a database of schema 12). Saturated: the set of learnt domains is
    /// full, so it cannot be trusted to hold every domain of ours: no recipient is sent to external either.
    /// </summary>
    public sealed class MailFlowRules
    {
        public const int RulesVersion = 1;
        /// <summary>At most this many learnt domains; a domain of a strong source that arrives when the set is full saturates it.</summary>
        public const int MaxLearnedDomains = 4096;
        /// <summary>The sender of an Originating event (the weakest source: a relay of applications is Originating too) is learnt only while the set holds fewer domains.</summary>
        public const int MaxOriginatingDomains = 1024;
        /// <summary>At most this many addresses of collected servers.</summary>
        public const int MaxServerAddresses = 1024;
        public const string DomainsKey = "mailflow_accepted_domains", RulesKey = "mailflow_rules", PendingKey = "mailflow_pending";
        /// <summary>
        /// The Send connectors of Exchange itself that hand a message to another transport service of the organization: the intra-organization
        /// connector, the EdgeSync connector of an Edge into its site, the front-end proxy, and the connector the Hybrid Configuration Wizard
        /// creates for Exchange Online (Outbound to Office 365 - GUID), whose recipients are mailboxes of the organization in the cloud.
        /// </summary>
        public static readonly string[] DefaultInternalConnectors = { "^Intra-Organization SMTP Send Connector$", "^EdgeSync - Inbound to ", "^Inbound Proxy ", "^Outbound to Office 365" };
        const string SentToExternal = "Sent to external";

        readonly SortedSet<string> _learned = new SortedSet<string>(StringComparer.Ordinal);
        readonly SortedSet<string> _servers = new SortedSet<string>(StringComparer.Ordinal);
        string[] _domains = new string[0], _connectors = new string[0], _defaults = DefaultInternalConnectors;
        System.Text.RegularExpressions.Regex _internal;
        int _addresses;
        public bool External = true;

        /// <summary>The rules of a database without the external status (schema 12 and older): every SENDEXTERNAL stays a hand-off.</summary>
        public static MailFlowRules Off { get { return new MailFlowRules { External = false }; } }
        internal static string SentToExternalStatus { get { return SentToExternal; } }

        public string[] LearnedDomains { get { return _learned.ToArray(); } }
        public int LearnedCount { get { return _learned.Count; } }
        public string[] InternalDomains { get { return (string[])_domains.Clone(); } }
        public string[] InternalConnectors { get { return (string[])_connectors.Clone(); } }
        public string[] Servers { get { return _servers.ToArray(); } }
        public int ServerCount { get { return _servers.Count; } }
        /// <summary>The set of learnt domains is full: it may miss a domain of ours, so no recipient is sent to external.</summary>
        public bool Saturated { get; private set; }
        /// <summary>At least one domain is known as ours: without one, every recipient would look foreign, so none is sent to external.</summary>
        public bool HasDomains { get { return _learned.Count + _domains.Length > 0; } }
        /// <summary>The rules can name a recipient sent to external: on, not saturated, and at least one domain known.</summary>
        public bool Active { get { return External && !Saturated && HasDomains; } }

        /// <summary>A copy with the configured lists of a collection: the learnt domains and the saturation are kept, the servers only ever grow.</summary>
        public MailFlowRules WithConfiguration(IEnumerable<string> internalDomains, IEnumerable<string> internalConnectors, IEnumerable<string> servers)
        {
            var copy = new MailFlowRules { External = External, Saturated = Saturated, _defaults = DefaultInternalConnectors, _addresses = _addresses };
            foreach (var d in _learned) copy._learned.Add(d);
            foreach (var s in _servers) copy._servers.Add(s);
            foreach (var s in servers ?? new string[0]) { string k = ServerKey(s); if (k.Length > 0) copy._servers.Add(k); }
            copy._domains = (internalDomains ?? new string[0]).Select(d => (d ?? "").Trim().TrimStart('@', '.').ToLowerInvariant()).Where(d => d.Length > 0)
                .Distinct(StringComparer.Ordinal).OrderBy(d => d, StringComparer.Ordinal).ToArray();
            copy._connectors = (internalConnectors ?? new string[0]).Where(p => !string.IsNullOrWhiteSpace(p)).Distinct(StringComparer.Ordinal).ToArray();
            return copy;
        }

        /// <summary>A copy of these rules (same lists, domains, servers and state).</summary>
        public MailFlowRules Copy() { var c = WithConfiguration(_domains, _connectors, null); c._defaults = _defaults; return c; }

        /// <summary>
        /// Adds a domain proved to be ours (lower case). strong: a DELIVER or Incoming RECEIVE recipient, or the sender of a STOREDRIVER event;
        /// otherwise the sender of an Originating event, learnt only below MaxOriginatingDomains. A strong domain that arrives when the set is full
        /// saturates it. True when the rules changed.
        /// </summary>
        internal bool Learn(string domain, bool strong = true)
        {
            if (string.IsNullOrEmpty(domain) || Saturated || _learned.Contains(domain)) return false;
            if (_learned.Count >= MaxLearnedDomains)
            {
                if (!strong) return false;
                Saturated = true;
                return true;
            }
            if (!strong && _learned.Count >= MaxOriginatingDomains) return false;
            _learned.Add(domain);
            return true;
        }

        /// <summary>
        /// The accepted domains a tracking event proves, strongest first: the recipients of a DELIVER (a mailbox here received it) and of an
        /// Incoming RECEIVE (mail from outside addressed to us), the sender of a STOREDRIVER SUBMIT or RECEIVE (a mailbox here sent it), then the
        /// sender of any other Originating event. Returns the number of changes.
        /// </summary>
        public int LearnFrom(string evt, string source, string sender, string recipients, string directionality)
        {
            int added = 0;
            if (evt == "DELIVER" || (evt == "RECEIVE" && string.Equals(directionality, "Incoming", StringComparison.OrdinalIgnoreCase)))
                foreach (var r in (recipients ?? "").Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries)) if (Learn(DomainOf(r))) added++;
            if (string.Equals(source, "STOREDRIVER", StringComparison.OrdinalIgnoreCase) && (evt == "SUBMIT" || evt == "RECEIVE"))
            { if (Learn(DomainOf(sender))) added++; }
            else if (string.Equals(directionality, "Originating", StringComparison.OrdinalIgnoreCase))
            { if (Learn(DomainOf(sender), false)) added++; }
            return added;
        }

        /// <summary>
        /// The address of a collected server that a tracking event shows: its server-ip, when its server-hostname names the server that logged
        /// the event or another collected server (the name and the address of one host). True when the address was added.
        /// </summary>
        public bool LearnServerAddress(string server, string serverHost, string serverIp)
        {
            if (string.IsNullOrWhiteSpace(serverIp) || string.IsNullOrWhiteSpace(serverHost) || _addresses >= MaxServerAddresses) return false;
            System.Net.IPAddress ip;
            if (!System.Net.IPAddress.TryParse(serverIp.Trim(), out ip)) return false;
            string host = ServerKey(serverHost);
            if (host != ServerKey(server) && !_servers.Contains(host)) return false;
            if (!_servers.Add(ServerKey(serverIp))) return false;
            _addresses++;
            return true;
        }

        /// <summary>The domain of an address (lower case); null without a usable one (no '@', an address literal, a space or an angle bracket).</summary>
        internal static string DomainOf(string address)
        {
            if (string.IsNullOrEmpty(address)) return null;
            string a = address.Trim();
            int at = a.LastIndexOf('@');
            if (at < 1 || at == a.Length - 1) return null;
            string d = a.Substring(at + 1).ToLowerInvariant();
            if (d[0] == '[' || d[0] == '.' || d.IndexOfAny(new[] { ' ', '<', '>', ';', ',', '"', '\'', '\t' }) >= 0) return null;
            System.Net.IPAddress ip;
            if (System.Net.IPAddress.TryParse(d, out ip)) return null;
            return d;
        }

        /// <summary>A domain or one of its parent domains is in the set (mail.contoso.com is in a set that holds contoso.com).</summary>
        internal static bool InDomainSet(string domain, ICollection<string> set)
        {
            if (string.IsNullOrEmpty(domain) || set.Count == 0) return false;
            for (string d = domain; ; )
            {
                if (set.Contains(d)) return true;
                int dot = d.IndexOf('.');
                if (dot < 0 || dot == d.Length - 1) return false;
                d = d.Substring(dot + 1);
            }
        }

        /// <summary>The accepted domains: a learnt or a configured one, exactly or as a parent domain.</summary>
        public bool IsAcceptedDomain(string domain)
        {
            if (string.IsNullOrEmpty(domain)) return false;
            if (InDomainSet(domain, _learned)) return true;
            foreach (var d in _domains) if (domain == d || domain.EndsWith("." + d, StringComparison.Ordinal)) return true;
            return false;
        }

        /// <summary>A recipient whose domain is known and not one of ours; false when its domain is unusable, no domain is known or the set is full.</summary>
        internal bool IsForeign(string recipient)
        {
            if (Saturated || !HasDomains) return false;
            string d = DomainOf(recipient);
            return d != null && !IsAcceptedDomain(d);
        }

        /// <summary>A connector that stays inside: a default or configured one, or no connector at all (nothing is claimed from a missing field).</summary>
        public bool IsInternalConnector(string connector)
        {
            if (string.IsNullOrWhiteSpace(connector)) return true;
            if (_internal == null)
                _internal = new System.Text.RegularExpressions.Regex(string.Join("|", _defaults.Concat(_connectors).Select(p => "(?:" + p + ")")),
                    System.Text.RegularExpressions.RegexOptions.IgnoreCase | System.Text.RegularExpressions.RegexOptions.CultureInvariant, TimeSpan.FromSeconds(2));
            // A match that exceeds the time limit twice claims nothing: the connector is taken as one that stays inside.
            for (int attempt = 0; attempt < 2; attempt++)
            {
                try { return _internal.IsMatch(connector); }
                catch (System.Text.RegularExpressions.RegexMatchTimeoutException) { }
            }
            return true;
        }

        internal bool IsCollected(string peer) { return !string.IsNullOrEmpty(peer) && _servers.Contains(peer); }

        /// <summary>The name a server is compared by: the first label of a host name in lower case; an address as written.</summary>
        internal static string ServerKey(string host)
        {
            if (string.IsNullOrWhiteSpace(host)) return "";
            string h = host.Trim();
            System.Net.IPAddress ip;
            if (System.Net.IPAddress.TryParse(h, out ip)) return h.ToLowerInvariant();
            return ShortHost(h);
        }

        /// <summary>The first label of a host name, in lower case.</summary>
        internal static string ShortHost(string host)
        {
            if (string.IsNullOrEmpty(host)) return "";
            int dot = host.IndexOf('.');
            return (dot < 0 ? host : host.Substring(0, dot)).ToLowerInvariant();
        }

        /// <summary>The next host of a SEND event: server-hostname, else server-ip.</summary>
        internal static string PeerKey(string serverHost, string serverIp) { return ServerKey(string.IsNullOrWhiteSpace(serverHost) ? serverIp : serverHost); }

        /// <summary>A reply that accepts the recipient: a 2xx SMTP code.</summary>
        internal static bool Accepted(string reply)
        {
            if (string.IsNullOrEmpty(reply)) return false;
            string r = reply.TrimStart();
            return r.Length >= 3 && r[0] == '2' && char.IsDigit(r[1]) && char.IsDigit(r[2]) && (r.Length == 3 || !char.IsDigit(r[3]));
        }

        public string DomainsText() { return string.Join(";", _learned); }

        public string RulesText()
        {
            var buffer = new System.Buffers.ArrayBufferWriter<byte>(256);
            using (var w = new Utf8JsonWriter(buffer))
            {
                w.WriteStartObject();
                w.WriteNumber("version", RulesVersion);
                foreach (var list in new[] { new KeyValuePair<string, IEnumerable<string>>("defaultConnectors", _defaults), new KeyValuePair<string, IEnumerable<string>>("internalConnectors", _connectors),
                    new KeyValuePair<string, IEnumerable<string>>("internalDomains", _domains), new KeyValuePair<string, IEnumerable<string>>("servers", _servers) })
                {
                    w.WriteStartArray(list.Key);
                    foreach (var x in list.Value) w.WriteStringValue(x);
                    w.WriteEndArray();
                }
                w.WriteBoolean("saturated", Saturated);
                w.WriteEndObject();
            }
            return Encoding.UTF8.GetString(buffer.WrittenSpan);
        }

        /// <summary>
        /// The rules of the two metadata texts (null: absent). Without rules text the defaults apply; an unreadable one gives no external status.
        /// Rules of another rule version keep their learnt domains, servers and saturation with External false: the next collection writes them
        /// again with the rules of this version, so the domains it learnt are not lost.
        /// </summary>
        public static MailFlowRules Parse(string rulesText, string domainsText)
        {
            var rules = new MailFlowRules();
            foreach (var d in (domainsText ?? "").Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries)) rules._learned.Add(d.Trim().ToLowerInvariant());
            if (string.IsNullOrEmpty(rulesText)) return rules;
            try
            {
                using (var doc = JsonDocument.Parse(rulesText))
                {
                    var root = doc.RootElement;
                    Func<string, string[]> list = name => root.GetProperty(name).EnumerateArray().Select(e => e.GetString()).Where(x => x != null).ToArray();
                    JsonElement flag;
                    if (root.TryGetProperty("saturated", out flag) && flag.ValueKind == JsonValueKind.True) rules.Saturated = true;
                    if (root.GetProperty("version").GetInt32() != RulesVersion)
                    {
                        rules.External = false;
                        JsonElement servers;
                        if (root.TryGetProperty("servers", out servers) && servers.ValueKind == JsonValueKind.Array)
                            foreach (var e in servers.EnumerateArray()) if (e.ValueKind == JsonValueKind.String) rules._servers.Add(e.GetString());
                        rules.CountAddresses();
                        return rules;
                    }
                    rules._defaults = list("defaultConnectors");
                    rules._connectors = list("internalConnectors");
                    rules._domains = list("internalDomains");
                    foreach (var s in list("servers")) rules._servers.Add(s);
                    rules.CountAddresses();
                    rules.IsInternalConnector("x");
                }
            }
            catch (Exception e) when (e is JsonException || e is KeyNotFoundException || e is InvalidOperationException || e is ArgumentException || e is FormatException) { return Off; }
            return rules;
        }

        void CountAddresses()
        {
            System.Net.IPAddress ip;
            _addresses = _servers.Count(s => System.Net.IPAddress.TryParse(s, out ip));
        }

        /// <summary>The stored rules of a database, read with the command factory of the caller (its connection and transaction).</summary>
        internal static MailFlowRules Read(Func<string, SqliteCommand> command)
        {
            string rules = null, domains = null;
            using (var c = command("SELECT key,value FROM metadata WHERE key IN('" + RulesKey + "','" + DomainsKey + "');"))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    string v = r.IsDBNull(1) ? null : Convert.ToString(r.GetValue(1), CultureInfo.InvariantCulture);
                    if (r.GetString(0) == RulesKey) rules = v; else domains = v;
                }
            return Parse(rules, domains);
        }

        /// <summary>
        /// The domains and server addresses that a collection learnt and has not applied yet (metadata mailflow_pending, JSON): the collection
        /// applies them once, at its end; one that was interrupted leaves them to the next. Empty lists when there are none.
        /// </summary>
        public static void ParsePending(string text, out string[] domains, out string[] servers)
        {
            string[] d = new string[0], s = new string[0];
            if (!string.IsNullOrEmpty(text))
                try
                {
                    using (var doc = JsonDocument.Parse(text))
                    {
                        var root = doc.RootElement;
                        Func<string, string[]> list = name =>
                        {
                            JsonElement e;
                            return root.ValueKind == JsonValueKind.Object && root.TryGetProperty(name, out e) && e.ValueKind == JsonValueKind.Array
                                ? e.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.GetString()).ToArray() : new string[0];
                        };
                        d = list("domains"); s = list("servers");
                    }
                }
                catch (JsonException) { }
            domains = d; servers = s;
        }

        public static string PendingText(IEnumerable<string> domains, IEnumerable<string> servers)
        {
            var buffer = new System.Buffers.ArrayBufferWriter<byte>(256);
            using (var w = new Utf8JsonWriter(buffer))
            {
                w.WriteStartObject();
                w.WriteStartArray("domains"); foreach (var d in domains) w.WriteStringValue(d); w.WriteEndArray();
                w.WriteStartArray("servers"); foreach (var s in servers) w.WriteStringValue(s); w.WriteEndArray();
                w.WriteEndObject();
            }
            return Encoding.UTF8.GetString(buffer.WrittenSpan);
        }

        /// <summary>Adds learnt domains and server addresses (the pending ones of an earlier collection), with the bounds of learning.</summary>
        internal void AddLearnt(IEnumerable<string> domains, IEnumerable<string> servers)
        {
            foreach (var d in domains) Learn((d ?? "").Trim().ToLowerInvariant());
            System.Net.IPAddress ip;
            foreach (var s in servers)
                if (!string.IsNullOrEmpty(s) && _addresses < MaxServerAddresses && System.Net.IPAddress.TryParse(s, out ip) && _servers.Add(s)) _addresses++;
        }

        /// <summary>The same rules and domains (the texts the metadata holds).</summary>
        public bool SameAs(MailFlowRules other)
        {
            return other != null && External == other.External && RulesText() == other.RulesText() && DomainsText() == other.DomainsText();
        }
    }
}
