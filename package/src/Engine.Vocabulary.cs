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
// =============================================================================
using System;
using System.Collections.Generic;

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
}
