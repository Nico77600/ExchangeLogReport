// =============================================================================
//  Exchange Log Report - engine, shared vocabulary
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The types several parts of the engine agree on:
//    ResultFamily, ResultCode, MessageMarks   the vocabulary of the result of a message. The numbers are stored in
//                                             message_rollup: once released they are never renumbered or reused.
//    ColumnClass, ColumnClasses               what a column of a dataset holds, for the report description and the
//                                             anonymised export.
//    StatClasses                              the upper bounds of the classes of the mail statistics.
//    MessageEventOrder                        the order of the tracking events of one message (rank of the event, then its content), in SQL and in memory.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace ExchangeLogReport
{
    public enum ResultFamily { None = 0, Delivered = 1, SentToNextHop = 2, EndNotVisible = 3, Pending = 4, NotDelivered = 5, NotSentByDesign = 6, RefusedAtTheDoor = 7, NotARecipient = 8 }

    /// <summary>The result of one recipient or of a message; ResultFamily is (int)code / 100.</summary>
    public enum ResultCode
    {
        Unknown = 0,
        DeliveredToMailbox = 100, DuplicateIgnored = 101,
        NextHop = 200,              // last SEND to a server whose logs are not collected
        NextHopOutside = 201,       // same label; the proof that the hand-off left the organization is kept for the statistics and the detail line
        NextHopExchangeOnline = 202,// same label; hybrid connector
        NextHopEdge = 210,          // the next hop matches an Edge server recorded by Discover
        CollectedServerNoEvent = 300, ReceivedNoLaterEvent = 301,
        DelayedInQueue = 400, AwaitingModeration = 401, InProgress = 402,
        RejectedByTransportRule = 500, RejectedByDestination = 501, RecipientNotFound = 502, MailboxFull = 503, NotAllowed = 504,
        Expired = 505, ModeratorRejected = 506, ModerationExpired = 507, DeletedByRuleOrAgent = 508, Poison = 509, CouldNotBeDelivered = 599,
        SuppressedByDesign = 600,
        SmtpRejected = 700, SmtpRetryAsked = 701, SmtpNotCompleted = 702,
        ListExpanded = 800, AddressResolved = 801, Redirected = 802
    }

    [Flags]
    public enum MessageMarks
    {
        None = 0, SeveralSendings = 1, DifferentMessages = 2, NotSure = 4, ContradictoryEvents = 8, CutInStorage = 16, SmtpLinkedIgnoringCase = 32,
        NonDeliveryReport = 256, DelayReport = 512, JournalReport = 1024, ApprovalRequest = 2048, HasReport = 4096
    }

    /// <summary>
    /// What a column holds. The anonymised export transforms a column by its class: account, address and device become pseudonyms, ip is truncated,
    /// domain is grouped, subject and text are removed, host is kept for a collected server, connector keeps the default connectors of Exchange and
    /// pseudonymises the names the administrators gave. None is for figures, times and fixed vocabularies.
    /// </summary>
    public static class ColumnClass
    {
        public const string None = "none", Account = "account", Address = "address", Ip = "ip", Device = "device",
                            Subject = "subject", Domain = "domain", Host = "host", Connector = "connector", Text = "text";
    }

    /// <summary>The upper bounds of the classes of the mail statistics (the last class is open).</summary>
    public static class StatClasses
    {
        public static readonly long[] DurationMs = { 1000, 2000, 5000, 10000, 30000, 60000, 300000, 900000, 3600000 };
        public static readonly long[] SizeKb = { 10, 100, 1024, 10240, 25600 };
    }

    /// <summary>
    /// The class of every column of every dataset of the report (and of the same datasets in the portal), by dataset name and column name. A column
    /// that is not listed is a figure, a time or a fixed vocabulary: class none. A column that carries a name, an address, an identifier or text taken
    /// from the logs is listed here with its class, so that a new column of such content is reviewed when it is added.
    /// </summary>
    public static class ColumnClasses
    {
        static readonly Dictionary<string, string> Table = Build();

        static Dictionary<string, string> Build()
        {
            var t = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Action<string, string, string[]> set = (dataset, cls, names) => { foreach (var n in names) t[dataset + "|" + n] = cls; };
            set("issues", ColumnClass.Account, new[] { "User", "Mailbox" });
            set("issues", ColumnClass.Ip, new[] { "Client IP" });
            set("issues", ColumnClass.Host, new[] { "Server", "Target server" });
            set("issues", ColumnClass.Text, new[] { "URL", "Request ID", "User agent", "Errors" });
            set("servers", ColumnClass.Host, new[] { "Server" });
            set("servers", ColumnClass.Text, new[] { "Protocol detail" });
            set("daily", ColumnClass.Host, new[] { "Server" });
            set("users", ColumnClass.Account, new[] { "User", "Mailbox" });
            set("users", ColumnClass.Host, new[] { "Servers" });
            set("users", ColumnClass.Ip, new[] { "Last client IP" });
            set("users", ColumnClass.Text, new[] { "Last user agent", "Protocol detail", "Clients and devices", "Identifiers", "Devices", "Device timeline" });
            set("clients", ColumnClass.Account, new[] { "User" });
            set("clients", ColumnClass.Host, new[] { "Servers" });
            set("clients", ColumnClass.Ip, new[] { "Client IPs" });
            set("clients", ColumnClass.Device, new[] { "Device ID", "Device", "Device identifier" });
            set("clients", ColumnClass.Text, new[] { "User agent" });
            set("authentication", ColumnClass.Host, new[] { "Servers" });
            set("authentication", ColumnClass.Text, new[] { "Clients detail" });
            set("operations", ColumnClass.Host, new[] { "Servers" });
            set("sessions", ColumnClass.Account, new[] { "User", "Mailbox" });
            set("sessions", ColumnClass.Ip, new[] { "Client IP" });
            set("sessions", ColumnClass.Host, new[] { "Front ends", "Back ends" });
            set("sessions", ColumnClass.Device, new[] { "Device ID", "Device", "Device identifier" });
            set("sessions", ColumnClass.Text, new[] { "Last error", "First error", "User agent", "Timeline" });
            set("messages", ColumnClass.Address, new[] { "Sender", "Recipients" });
            set("messages", ColumnClass.Subject, new[] { "Subject" });
            set("messages", ColumnClass.Host, new[] { "Servers" });
            set("messages", ColumnClass.Text, new[] { "Message ID", "Route", "SMTP transcripts", "Chronology", "Result", "Recipient results", "Report of", "Reported by" });
            set("smtp", ColumnClass.Host, new[] { "Server", "HELO" });
            set("smtp", ColumnClass.Connector, new[] { "Connector" });
            set("mailstatsconnectors", ColumnClass.Host, new[] { "Server" });
            set("mailstatsconnectors", ColumnClass.Connector, new[] { "Connector" });
            set("smtp", ColumnClass.Ip, new[] { "Remote", "Local" });
            set("smtp", ColumnClass.Address, new[] { "Mail from", "Recipients" });
            set("smtp", ColumnClass.Account, new[] { "Authenticated user" });
            set("smtp", ColumnClass.Text, new[] { "Message ID", "Response", "Session ID", "Transcript", "Identity evidence" });
            set("smtpclients", ColumnClass.Ip, new[] { "Remote IP" });
            set("smtpclients", ColumnClass.Host, new[] { "HELO", "Server", "Servers" });
            set("smtpclients", ColumnClass.Connector, new[] { "Connectors", "Connector" });
            set("smtpclients", ColumnClass.Address, new[] { "Senders" });
            set("smtpclients", ColumnClass.Account, new[] { "Authenticated user", "Authenticated users" });
            set("smtpclients", ColumnClass.Text, new[] { "Last error", "Transactions detail", "Identity evidence" });
            set("smtpdestinations", ColumnClass.Ip, new[] { "Remote IP" });
            set("smtpdestinations", ColumnClass.Host, new[] { "Remote host", "Servers" });
            set("smtpdestinations", ColumnClass.Connector, new[] { "Connector" });
            set("smtpdestinations", ColumnClass.Address, new[] { "Senders" });
            set("smtpdestinations", ColumnClass.Text, new[] { "Last error", "Transactions detail" });
            return t;
        }

        /// <summary>The class of a column of a dataset (not case sensitive); none for a column that is not listed.</summary>
        public static string Of(string dataset, string column)
        {
            string cls;
            return dataset != null && column != null && Table.TryGetValue(dataset + "|" + column, out cls) ? cls : ColumnClass.None;
        }
    }

    /// <summary>
    /// The order of the tracking events of one message, the same for everyone who reads them: the rollup rows, the result of a message, the verification, the
    /// detail of a message, the route and the chronology. It depends on the content of the events only, never on the row id, which follows the order in which
    /// the files were applied: two collections of the same logs give the same order.
    ///   1. time_ms
    ///   2. the rank of the event, the natural order of the steps of one instant: the receipt, the routing, the failures, the hand-over, the delivery, the reports
    ///   3. the event id, the server, then every other column the readers read from the event row, in the order of Columns
    ///   4. the row id, only for events identical in every column above (no reader can tell them apart)
    /// SqlOrder and Compare are the two forms of this one definition; the held rows of a collection use Compare, every statement SqlOrder.
    /// </summary>
    internal static class MessageEventOrder
    {
        /// <summary>The rank of an event that is not in the table: with the failures, after the routing and before the hand-over.</summary>
        internal const double UnknownRank = 5;

        // The order of the steps of one instant, as the route reads it: the receipt, the routing, the hand-over, the delivery.
        static readonly KeyValuePair<string, double>[] RankTable = {
            new KeyValuePair<string, double>("RECEIVE", 0), new KeyValuePair<string, double>("SUBMIT", 1), new KeyValuePair<string, double>("INITMESSAGECREATED", 1),
            new KeyValuePair<string, double>("RESUBMIT", 1.5), new KeyValuePair<string, double>("RESOLVE", 2), new KeyValuePair<string, double>("REDIRECT", 2),
            new KeyValuePair<string, double>("EXPAND", 2), new KeyValuePair<string, double>("DUPLICATEEXPAND", 2), new KeyValuePair<string, double>("DUPLICATEREDIRECT", 2),
            new KeyValuePair<string, double>("AGENTINFO", 3), new KeyValuePair<string, double>("TRANSFER", 4), new KeyValuePair<string, double>("DROP", 5),
            new KeyValuePair<string, double>("FAIL", 5), new KeyValuePair<string, double>("DEFER", 5), new KeyValuePair<string, double>("POISONMESSAGE", 5),
            new KeyValuePair<string, double>("DELIVERFAIL", 5.5), new KeyValuePair<string, double>("SEND", 6), new KeyValuePair<string, double>("SENDEXTERNAL", 6),
            new KeyValuePair<string, double>("DELIVER", 7), new KeyValuePair<string, double>("DUPLICATEDELIVER", 7), new KeyValuePair<string, double>("PROCESSMEETINGMESSAGE", 7.5),
            new KeyValuePair<string, double>("DSN", 8), new KeyValuePair<string, double>("BADMAIL", 8), new KeyValuePair<string, double>("MODERATIONEXPIRE", 8) };

        static readonly Dictionary<string, double> Ranks = Build();

        static Dictionary<string, double> Build()
        {
            var ranks = new Dictionary<string, double>(StringComparer.Ordinal);
            foreach (var entry in RankTable) ranks.Add(entry.Key, entry.Value);
            return ranks;
        }

        /// <summary>The rank of an event id (upper case; null and the ids that are not in the table have the UnknownRank).</summary>
        internal static double RankOf(string eventId)
        {
            double rank;
            return eventId != null && Ranks.TryGetValue(eventId, out rank) ? rank : UnknownRank;
        }

        /// <summary>The columns of the event row after the rank and up to the row id, in the order they are compared: all the columns a reader reads from an event.</summary>
        internal static readonly string[] Columns = {
            "event_id", "server", "source", "internal_id", "sender", "recipients", "recipient_status", "recipient_count", "total_bytes", "subject", "client_ip", "client_host",
            "server_host", "connector", "source_context", "directionality", "related_recipient", "reference", "server_ip", "network_id", "custom_data" };

        /// <summary>The rank of the event as an SQL expression on the column given (NULL and the unknown ids have the UnknownRank).</summary>
        internal static string RankSql(string eventIdColumn)
        {
            var text = new StringBuilder("CASE ").Append(eventIdColumn);
            foreach (var entry in RankTable) text.Append(" WHEN '").Append(entry.Key).Append("' THEN ").Append(entry.Value.ToString(CultureInfo.InvariantCulture));
            return text.Append(" ELSE ").Append(UnknownRank.ToString(CultureInfo.InvariantCulture)).Append(" END").ToString();
        }

        /// <summary>The terms of an ORDER BY over message_event (the columns of the table, qualified by alias when one is given), without the leading ORDER BY. customData false: the table of a schema before 14, which has no custom_data.</summary>
        internal static string SqlOrderOf(string alias, bool customData = true)
        {
            string prefix = string.IsNullOrEmpty(alias) ? "" : alias + ".";
            var text = new StringBuilder(prefix).Append("time_ms,").Append(RankSql(prefix + "event_id"));
            foreach (var column in Columns) if (customData || column != "custom_data") text.Append(',').Append(prefix).Append(column);
            return text.Append(',').Append(prefix).Append("id").ToString();
        }

        /// <summary>The terms of ORDER BY for the columns of message_event with no alias.</summary>
        internal static readonly string SqlOrder = SqlOrderOf(null);

        /// <summary>An ORDER BY over one message identity: the same as the one of the index (msg_hash, time_ms) gives, ties settled by content.</summary>
        internal static readonly string OrderBy = " ORDER BY " + SqlOrder + ";";

        /// <summary>The same for the table of a schema before 14, which has no custom_data column (the steps of an upgrade that reconcile the message rollups before schema 14).</summary>
        internal static readonly string OrderByBefore14 = " ORDER BY " + SqlOrderOf(null, false) + ";";

        /// <summary>The ORDER BY over one message identity for the table of the shape given (customData false: before schema 14).</summary>
        internal static string OrderByOf(bool customData) { return customData ? OrderBy : OrderByBefore14; }

        /// <summary>The order the events were read in by a database written before their order was settled by content (before schema 15): time, then the row id.</summary>
        internal const string StoredOrderBy = " ORDER BY time_ms,id;";

        static int Text(string a, string b)
        {
            if (ReferenceEquals(a, b)) return 0;
            if (a == null) return -1;
            if (b == null) return 1;
            return Store.CompareUtf8Binary(a, b);
        }

        static int Number(long a, long b) { return a < b ? -1 : a > b ? 1 : 0; }

        /// <summary>The order of two held events: the same as SqlOrder gives the same rows once stored (BINARY text, NULL first).</summary>
        internal static int Compare(HeldRollupRows.HeldEvent a, HeldRollupRows.HeldEvent b)
        {
            int c = Number(a.TimeMs, b.TimeMs);
            if (c != 0) return c;
            c = a.Rank < b.Rank ? -1 : a.Rank > b.Rank ? 1 : 0;
            if (c != 0) return c;
            if ((c = Text(a.EventId, b.EventId)) != 0 || (c = Text(a.Server, b.Server)) != 0 || (c = Text(a.Source, b.Source)) != 0 || (c = Text(a.InternalId, b.InternalId)) != 0 ||
                (c = Text(a.Sender, b.Sender)) != 0 || (c = Text(a.Recipients, b.Recipients)) != 0 || (c = Text(a.RecipientStatus, b.RecipientStatus)) != 0 ||
                (c = Number(a.RecipientCount, b.RecipientCount)) != 0 || (c = Number(a.TotalBytes, b.TotalBytes)) != 0 || (c = Text(a.Subject, b.Subject)) != 0 ||
                (c = Text(a.ClientIp, b.ClientIp)) != 0 || (c = Text(a.ClientHost, b.ClientHost)) != 0 || (c = Text(a.ServerHost, b.ServerHost)) != 0 ||
                (c = Text(a.Connector, b.Connector)) != 0 || (c = Text(a.SourceContext, b.SourceContext)) != 0 || (c = Text(a.Directionality, b.Directionality)) != 0 ||
                (c = Text(a.Related, b.Related)) != 0 || (c = Text(a.Reference, b.Reference)) != 0 || (c = Text(a.ServerIp, b.ServerIp)) != 0 ||
                (c = Text(a.NetworkId, b.NetworkId)) != 0 || (c = Text(a.CustomData, b.CustomData)) != 0) return c;
            return Number(a.RowId, b.RowId);
        }
    }
}
