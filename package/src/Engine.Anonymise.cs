// =============================================================================
//  Exchange Log Report - engine, anonymised report
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The anonymised export (ReportBuilder.ApplyAnonymisation, declared in Engine.Report.cs, is implemented here): it runs last, on the finished
//  datasets, and transforms every column by its class (Engine.Vocabulary.cs):
//    account, address, device   a pseudonym: HMAC-SHA256 of the value under a secret key, shortened (user-, mbox-, device- and a hexadecimal tail).
//                               The domain of an address is kept when it is one of ours; an external domain is grouped, pseudonymised or kept
//                               (ReportRequest.AnonymiseExternalDomains).
//    ip                         cut to a network (IPv4 /24, IPv6 /48 by default).
//    host, connector            kept for a collected server and for the default connectors of Exchange, a pseudonym otherwise.
//    domain                     kept when it is ours, else as the address domains.
//    subject, text              removed. A detail column (timeline, route, transcript, chronology) is removed too.
//  The key is made for each export and kept nowhere, unless the operator asks for a key file (AnonymiseKeyMode). The export is closed on failure:
//  a column that has no class and was not reviewed, a class this file does not know, an ext field without a declared class, a key file that is
//  missing or unreadable, or a personal value found in a text that is kept, stops the report with no file written. No error message holds a value.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace ExchangeLogReport
{
    /// <summary>The options of the anonymised export (the host copies them by name when the engine has the field).</summary>
    public sealed partial class ReportRequest
    {
        /// <summary>Write the anonymised export: nothing of a personal class leaves the engine.</summary>
        public bool Anonymise;
        /// <summary>Report.Anonymise.KeyFile: read or created only when AnonymiseKeyMode asks for the file.</summary>
        public string AnonymiseKeyFile;
        /// <summary>PerExport (a key made for this export and kept nowhere), File (the key file must exist) or CreateFile (made when it is missing).</summary>
        public string AnonymiseKeyMode = "PerExport";
        /// <summary>Report.Anonymise.ExternalDomains: Group, Pseudonym or Keep.</summary>
        public string AnonymiseExternalDomains = "Group";
        /// <summary>Bits of an IPv4 address that are kept (8 to 32) and of an IPv6 address (16 to 128).</summary>
        public int AnonymiseIpv4Bits = 24, AnonymiseIpv6Bits = 48;
        internal Anonymiser AnonymiserState;
    }

    public static partial class ReportBuilder
    {
        static partial void ApplyAnonymisation(ReportContext x)
        {
            if (!x.Request.Anonymise) return;
            Anonymiser.Apply(x);
        }

        /// <summary>The main problems of the e-mail summary of an anonymised report: the same transformation as the datasets they come from.</summary>
        internal static void AnonymiseHighlights(ReportContext x) { Anonymiser.Highlights(x); }
    }

    internal sealed class Anonymiser
    {
        internal const string KeyHeader = "ELR-ANON-KEY-1:";
        internal const string ExternalLabel = "external";
        const int KeyBytes = 32, CacheLimit = 500000, KeptLimit = 200000, MaxItems = 8192;

        /// <summary>What a column becomes.</summary>
        internal enum Act { Keep, Drop, Account, Address, Ip, Device, Host, Domain, Connector, IpHost, ProtocolDetailServers, ProtocolDetailUsers }

        /// <summary>What an ext field is.</summary>
        enum Field { Vocabulary, Sentence, Text, Host, Ip, Connector, Address, Account, Domain, Computer, TaskName, ObjectName, NextHop }

        // Words that stand for "no value": kept as they are in a column of a personal class.
        static readonly HashSet<string> Markers = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { "not available", "not applicable", "unknown", "anonymous", "none", "missing", "-", "<>", "(none)", "n/a" };

        static readonly Dictionary<string, int> Namespaces = new Dictionary<string, int>(StringComparer.Ordinal)
            { { "user", 1 }, { "mbox", 2 }, { "addr", 3 }, { "ip", 4 }, { "host", 5 }, { "device", 6 }, { "connector", 7 }, { "domain", 8 }, { "computer", 9 }, { "task", 10 }, { "object", 11 } };

        static readonly Regex Separators = new Regex(@"(\s*[,;]\s*|\s+>\s+)", RegexOptions.CultureInvariant);
        static readonly Regex CountSuffix = new Regex(@"^(?<v>.*?)(?<n>\s+x\d+)$", RegexOptions.CultureInvariant | RegexOptions.Singleline);
        static readonly Regex Composite = new Regex(@"^(?<ip>[^\s()]+)(?: \((?<host>.*)\))?$", RegexOptions.CultureInvariant | RegexOptions.Singleline);
        static readonly Regex Angle = new Regex(@"<([^<>]*)>\s*$", RegexOptions.CultureInvariant);
        static readonly Regex ConnectorKnown = new Regex(@"^(?:Default Frontend|Client Frontend|Outbound Proxy Frontend|Client Proxy|Default) (?<s>.+)$", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);
        static readonly string[] ConnectorFixed = { "Intra-Organization SMTP Send Connector", "Inbound Proxy Internal Send Connector" };
        static readonly char[] SentenceBreaks = { ' ', '\t', '\r', '\n', ',', ';', '(', ')', '"', '\'', '<', '>', '[', ']', '{', '}' };

        // The columns that carry no personal value and that were reviewed for that, by dataset: a column of class none that is not here stops the export.
        static readonly Dictionary<string, HashSet<string>> Reviewed = BuildReviewed();

        static Dictionary<string, HashSet<string>> BuildReviewed()
        {
            var t = new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);
            Action<string, string[]> set = (dataset, names) => t[dataset] = new HashSet<string>(names, StringComparer.OrdinalIgnoreCase);
            set("servers", new[] { "Verdict", "Real users", "Requests", "Failed requests", "Unresolved failures", "Protocols", "First activity", "Last activity", "Active days", "SMTP received", "SMTP sent", "SMTP rejected", "Messages", "Deliveries", "Message failures" });
            set("daily", new[] { "Day", "Real users", "Requests", "Failed requests", "SMTP received", "SMTP sent", "Messages" });
            set("users", new[] { "Protocols", "Clients", "Requests", "Failed requests", "Unresolved failures", "Active days", "First seen", "Last seen", "Authentication" });
            set("clients", new[] { "Protocol", "Client", "Device type", "Requests", "Failures", "Active days", "First seen", "Last seen", "Authentication", "Identified by" });
            set("operations", new[] { "Protocol", "Operation", "Requests", "Share of protocol (%)", "Failures", "Failure rate (%)", "Slow", "Average (ms)", "Max (ms)" });
            set("authentication", new[] { "Protocol", "Authentication", "OAuth possible", "Users", "Clients", "Devices", "Requests", "Failed requests", "Active days", "First seen", "Last seen" });
            set("smtpclients", new[] { "Transactions", "Accepted", "Rejected", "Deferred", "Not completed", "Recipients", "TLS", "Authentication", "First seen", "Last seen", "Authentication mechanism", "Authentication result", "Last AUTH attempt", "Transactions without authenticated user", "Side" });
            set("smtpdestinations", new[] { "Transactions", "Sent", "Deferred", "Failed", "Not completed", "Recipients", "TLS", "First seen", "Last seen", "Side" });
            set("sessions", new[] { "Start", "End", "Duration", "Outcome", "Protocol", "Client", "Requests", "Failures", "Slow", "Average (ms)", "Max (ms)", "Operations", "Software", "Client mode", "Connections", "Session ID", "Authentication" });
            set("issues", new[] { "Time", "Source", "Protocol", "Client", "Method", "Action", "Status", "Sub-status", "Win32 status", "Back-end status", "Error code", "Authentication", "Duration (ms)", "Outcome", "Resolution", "Recovered after" });
            set("messages", new[] { "First event", "Last event", "Duration", "Status", "Recipient count", "Delivered", "Failed", "Size (KB)", "Direction", "Events", "SMTP sessions", "Family", "Result code", "Sendings", "Marks", "Status (3.1)", "Deferrals" });
            set("smtp", new[] { "Time", "End", "Direction", "Role", "TLS", "Authentication", "Recipient count", "Status", "Authentication mechanism", "Authentication result", "Last AUTH attempt" });
            set("mailstatshourly", new[] { "Hour", "Messages", "SMTP received", "SMTP sent", "Refused", "Deferred", "Connections" });
            set("mailstatsconnectors", new[] { "Direction", "Transactions", "Sessions with mail", "Connections", "Refused", "Deferred", "TLS (%)", "Signed in (%)" });
            set("mailstatsdomains", new[] { "Side", "Own", "Messages", "Share (%)", "Volume (bytes)", "Refused" });
            return t;
        }

        // Ext fields by path (module, field names, [] for an array level). A string at a path that is not here, and not named by a suffix rule, stops the export.
        static readonly Dictionary<string, Field> ExtFields = BuildExtFields();
        static readonly Dictionary<string, Field> ExtSuffixes = new Dictionary<string, Field>(StringComparer.Ordinal) { { "reason", Field.Text }, { "by", Field.Account } };

        static Dictionary<string, Field> BuildExtFields()
        {
            var t = new Dictionary<string, Field>(StringComparer.Ordinal);
            Action<Field, string[]> set = (field, paths) => { foreach (var p in paths) t[p] = field; };
            set(Field.Vocabulary, new[] {
                "mailStatistics/notes[]", "mailStatistics/selection/direction", "mailStatistics/hourly/unit", "mailStatistics/hourly/zone",
                "mailStatistics/connectors[]/direction", "mailStatistics/tls[]/direction", "mailStatistics/tls[]/version", "mailStatistics/tls[]/cipher", "mailStatistics/relays[]/tls",
                "mailStatistics/refusals[]/code", "mailStatistics/refusals[]/enhanced", "mailStatistics/refusals[]/meaning", "mailStatistics/refusals[]/kind", "mailStatistics/refusals[]/by", "mailStatistics/refusals[]/direction",
                "mailStatistics/hosts[]/tls", "mailStatistics/hosts[]/side", "mailStatistics/destinations[]/tls", "mailStatistics/destinations[]/side",
                "queues/servers[]/episodes[]/kind",
                "onboarding/firstDay", "onboarding/lastDay", "onboarding/options/howToRead", "onboarding/coverage[]/family", "onboarding/firstLine/family", "onboarding/lastLine/family",
                "onboarding/since[]/id", "onboarding/longRunningPatterns[]",
                "health/checkedUtc", "health/tasks[]/lastRunUtc", "health/tasks[]/nextRunUtc", "health/tasks[]/lastResultHex", "health/tasks[]/state", "health/tasks[]/case",
                "health/discover/lastUtc", "health/discover/messages[]/case" });
            set(Field.Vocabulary, ClientAccessFigures.ExtVocabulary);
            set(Field.Vocabulary, SummaryFigures.ExtVocabulary);
            set(Field.Sentence, SummaryFigures.ExtSentences);
            set(Field.Host, SummaryFigures.ExtHosts);
            set(Field.Host, new[] { "mailStatistics/selection/servers[]", "mailStatistics/connectors[]/server", "mailStatistics/relays[]/helo", "mailStatistics/hosts[]/helo", "queues/servers[]/server", "queues/indicators[][]", "queues/nextHops[]/server",
                "onboarding/coverage[]/server", "onboarding/firstLine/server", "onboarding/lastLine/server" });
            set(Field.Ip, new[] { "mailStatistics/relays[]/host", "mailStatistics/hosts[]/host", "mailStatistics/destinations[]/host" });
            set(Field.Connector, new[] { "mailStatistics/connectors[]/connector", "mailStatistics/relays[]/connector", "mailStatistics/destinations[]/connector" });
            set(Field.Address, new[] { "mailStatistics/addresses/sender[]/address", "mailStatistics/addresses/recipient[]/address" });
            set(Field.Domain, new[] { "mailStatistics/domains/sender[]/domain", "mailStatistics/domains/recipient[]/domain" });
            set(Field.NextHop, new[] { "queues/nextHops[]/nextHop" });
            set(Field.Computer, new[] { "health/checkedOn" });
            set(Field.TaskName, new[] { "health/tasks[]/name" });
            set(Field.Text, new[] { "health/tasks[]/advice", "health/tasks[]/text", "health/discover/messages[]/text" });
            set(Field.ObjectName, new[] { "health/discover/unknown[]" });
            set(Field.Host, new[] { "views/client/notCollected[]", "views/usage/servers[]/server", "views/mail/servers[]/server", "views/mail/tiles/highestQueue/server", "views/mail/tiles/deferred/server", "views/mail/tiles/backPressure/server" });
            set(Field.Vocabulary, new[] { "views/mail/tiles/backPressure/source", "views/mail/tiles/backPressure/serverSource", "views/mail/servers[]/functions", "views/usage/servers[]/functions", "queues/servers[]/functions", "onboarding/coverage[]/functions" });
            set(Field.Vocabulary, new[] { "views/trends/from", "views/trends/to", "views/trends/weeks[]/start", "views/trends/weeks[]/end", "views/trends/weeks[]/iso",
                "views/trends/coverage/usage/from", "views/trends/coverage/usage/to", "views/trends/coverage/client/from", "views/trends/coverage/client/to",
                "views/trends/coverage/mail/from", "views/trends/coverage/mail/to", "views/trends/coverage/mailReason" });
            set(Field.Host, new[] { "views/trends/servers[]/name" });
            set(Field.Host, new[] { "views/queueDatabase/servers[]/server", "views/databases/databases[]/server" });
            set(Field.ObjectName, new[] { "views/databases/databases[]/database" });
            set(Field.Vocabulary, new[] { "views/databases/databases[]/projection" });
            set(Field.Host, new[] { "views/health/servers[]/server", "views/health/tiles/within/over[]", "views/health/tiles/mapi/server", "views/health/tiles/ldap/server",
                "views/health/tiles/slowestDatabase/server", "views/health/tiles/leastFree/server", "views/health/tiles/processor/server", "views/health/tiles/memory/server",
                "views/health/tiles/diskWrites/server", "views/health/tiles/queueVolume/server", "views/healthHours/servers[]/server", "views/healthHours/incidents[]/server",
                "views/healthCounters/servers[]/server", "views/databases/latency/servers[]", "views/databases/latency/databases[]/server" });
            set(Field.ObjectName, new[] { "views/health/tiles/slowestDatabase/database", "views/health/tiles/leastFree/database", "views/healthHours/incidents[]/minutes[]/instance",
                "views/databases/latency/databases[]/database" });
            set(Field.Vocabulary, new[] { "views/health/servers[]/gap", "views/health/servers[]/recognised", "views/health/tiles/leastFree/projection", "views/healthHours/servers[]/levels", "views/health/catalogue[]/object",
                "views/health/catalogue[]/name", "views/health/catalogue[]/family", "views/health/catalogue[]/unit", "views/health/catalogue[]/direction", "views/health/catalogue[]/basis", "views/healthCounters/servers[]/gap",
                "views/healthCounters/servers[]/rows[]/state", "views/mail/servers[]/pressureSource", "views/health/servers[]/role", "views/healthHours/servers[]/role",
                "views/healthCounters/servers[]/role", "queues/servers[]/pressure/noValue[]/process", "views/mail/servers[]/pressureNoValue[]" });
            return t;
        }

        // ------------------------------------------------------------------ state

        readonly byte[] _key;
        readonly string _keyMode, _externalDomains;
        readonly string _keyId;
        readonly int _v4, _v6;
        readonly MailFlowRules _rules;
        readonly Dictionary<string, string> _servers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<long, ulong> _seen = new Dictionary<long, ulong>();
        readonly Dictionary<string, Dictionary<string, string>> _cache = new Dictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
        readonly Dictionary<string, long> _distinct = new Dictionary<string, long>(StringComparer.Ordinal);
        readonly HashSet<ulong> _sensitive = new HashSet<ulong>();
        readonly HashSet<string> _kept = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        readonly List<KeyValuePair<string, string>> _keptText = new List<KeyValuePair<string, string>>();
        readonly HashSet<string> _domainsSeen = new HashSet<string>(StringComparer.Ordinal);
        readonly HashSet<string> _ownDomains = new HashSet<string>(StringComparer.Ordinal);
        long _collisions, _keptSkipped;

        Anonymiser(ReportRequest q, MailFlowRules rules, byte[] key, string keyMode, string keyId)
        {
            _key = key; _keyMode = keyMode; _keyId = keyId; _rules = rules;
            _externalDomains = Choice(q.AnonymiseExternalDomains, new[] { "Group", "Pseudonym", "Keep" }, "AnonymiseExternalDomains");
            if (q.AnonymiseIpv4Bits < 8 || q.AnonymiseIpv4Bits > 32) throw new ArgumentOutOfRangeException("AnonymiseIpv4Bits", "The bits kept of an IPv4 address must be 8 to 32.");
            if (q.AnonymiseIpv6Bits < 16 || q.AnonymiseIpv6Bits > 128) throw new ArgumentOutOfRangeException("AnonymiseIpv6Bits", "The bits kept of an IPv6 address must be 16 to 128.");
            _v4 = q.AnonymiseIpv4Bits; _v6 = q.AnonymiseIpv6Bits;
            foreach (var d in rules.LearnedDomains.Concat(rules.InternalDomains)) if (!string.IsNullOrWhiteSpace(d)) _ownDomains.Add(d.Trim().ToLowerInvariant().TrimEnd('.'));
        }

        static string Choice(string value, string[] allowed, string name)
        {
            string text = (value ?? "").Trim();
            foreach (var a in allowed) if (string.Equals(a, text, StringComparison.OrdinalIgnoreCase)) return a;
            throw new ArgumentOutOfRangeException(name, name + " must be " + string.Join(", ", allowed.Take(allowed.Length - 1)) + " or " + allowed[allowed.Length - 1] + ".");
        }

        // ------------------------------------------------------------------ the key

        static byte[] ResolveKey(ReportRequest q, ReportResult result, out string mode, out string keyId)
        {
            mode = Choice(q.AnonymiseKeyMode, new[] { "PerExport", "File", "CreateFile" }, "AnonymiseKeyMode");
            keyId = null;
            if (mode == "PerExport") return RandomNumberGenerator.GetBytes(KeyBytes);
            if (string.IsNullOrWhiteSpace(q.AnonymiseKeyFile)) throw new InvalidOperationException("The anonymised export needs a key file (Report.Anonymise.KeyFile) and none is set. No report was written.");
            string path = Path.GetFullPath(q.AnonymiseKeyFile.Trim());
            byte[] key;
            if (File.Exists(path))
            {
                key = ReadKeyFile(path);
                WarnAccess(path, result);
            }
            else if (mode == "CreateFile") key = CreateKeyFile(path);
            else throw new FileNotFoundException("The anonymisation key file was not found: " + path + ". Create it once with Report.Anonymise.KeyMode = CreateFile. No report was written.");
            keyId = Convert.ToHexString(SHA256.HashData(key)).Substring(0, 8).ToLowerInvariant();
            return key;
        }

        static byte[] ReadKeyFile(string path)
        {
            string text = File.ReadAllText(path, Encoding.UTF8).Trim();
            byte[] key = null;
            if (text.StartsWith(KeyHeader, StringComparison.OrdinalIgnoreCase))
            {
                try { key = Convert.FromBase64String(text.Substring(KeyHeader.Length).Trim()); } catch (FormatException) { key = null; }
            }
            if (key == null || key.Length < KeyBytes) throw new InvalidDataException("The file " + path + " is not an anonymisation key file written by this tool. No report was written.");
            return key;
        }

        // SYSTEM, the administrators and the account that writes the file, no inheritance: security identifiers only, the names depend on the language of Windows.
        static byte[] CreateKeyFile(string path)
        {
            byte[] key = RandomNumberGenerator.GetBytes(KeyBytes);
            string folder = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(folder)) Directory.CreateDirectory(folder);
            var security = new FileSecurity();
            security.SetAccessRuleProtection(true, false);
            foreach (var sid in new[] { new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), WindowsIdentity.GetCurrent().User })
                security.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl, AccessControlType.Allow));
            try
            {
                using (var stream = FileSystemAclExtensions.Create(new FileInfo(path), FileMode.CreateNew, FileSystemRights.FullControl, FileShare.None, 4096, FileOptions.None, security))
                {
                    var bytes = new UTF8Encoding(false).GetBytes(KeyHeader + Convert.ToBase64String(key) + "\r\n");
                    stream.Write(bytes, 0, bytes.Length);
                }
            }
            catch (IOException) when (File.Exists(path)) { return ReadKeyFile(path); }
            return key;
        }

        static void WarnAccess(string path, ReportResult result)
        {
            try
            {
                var security = new FileInfo(path).GetAccessControl();
                if (!security.AreAccessRulesProtected)
                    result.Warnings.Add("The anonymisation key file " + path + " inherits the permissions of its folder: restrict it to SYSTEM, the administrators and the account that runs the report.");
            }
            catch (Exception e) when (e is IOException || e is UnauthorizedAccessException || e is PlatformNotSupportedException) { }
        }

        // ------------------------------------------------------------------ entry points

        internal static void Apply(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            // The options are checked before a key file is made.
            Choice(q.AnonymiseExternalDomains, new[] { "Group", "Pseudonym", "Keep" }, "AnonymiseExternalDomains");
            Choice(q.AnonymiseKeyMode, new[] { "PerExport", "File", "CreateFile" }, "AnonymiseKeyMode");
            if (q.AnonymiseIpv4Bits < 8 || q.AnonymiseIpv4Bits > 32) throw new ArgumentOutOfRangeException("AnonymiseIpv4Bits", "The bits kept of an IPv4 address must be 8 to 32.");
            if (q.AnonymiseIpv6Bits < 16 || q.AnonymiseIpv6Bits > 128) throw new ArgumentOutOfRangeException("AnonymiseIpv6Bits", "The bits kept of an IPv6 address must be 16 to 128.");
            // Every plan is made before a key file is made and before the first row changes: a column that cannot be handled stops the export with nothing written.
            var plans = new List<KeyValuePair<Dataset, Act[]>>();
            foreach (var d in x.Sets) if (d != null) plans.Add(new KeyValuePair<Dataset, Act[]>(d, Plan(d)));
            string mode, keyId;
            byte[] key = ResolveKey(q, x.Result, out mode, out keyId);
            MailFlowRules rules = x.Store == null ? MailFlowRules.Off : MailFlowRules.Read(sql => x.Store.Command(sql));
            var a = new Anonymiser(q, rules, key, mode, keyId);
            a.LearnServers(x);
            foreach (var p in plans) a.Rewrite(x, p.Key, p.Value);
            a.RewriteFailures(x);
            a.RewriteServerRows(x);
            a.RewriteExt(x);
            a.RewriteRequest(x);
            a.Check(x);
            a.Describe(x);
            q.AnonymiserState = a;
        }

        internal static void Highlights(ReportBuilder.ReportContext x)
        {
            var a = x.Request.AnonymiserState;
            var list = x.Result.Highlights;
            if (a == null) { list.Clear(); return; }
            foreach (var h in list)
            {
                if (h.Columns == null) { h.Rows.Clear(); continue; }
                var acts = h.Columns.Select(c => HighlightAct(h.Title, c)).ToArray();
                foreach (var row in h.Rows)
                    for (int i = 0; i < row.Length; i++) row[i] = i < acts.Length ? (string)a.Text(acts[i], row[i]) : null;
            }
        }

        static readonly HashSet<string> HighlightKept = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { "Unresolved", "Protocols", "Last failure", "Outcome", "Failures", "Start", "Protocol", "Users", "Devices", "Requests", "Last seen", "Transactions", "Rejected", "Deferred", "Failed" };

        static Act HighlightAct(string title, string column)
        {
            switch (column)
            {
                case "User": return Act.Account;
                case "Servers": return Act.Host;
                case "Destination": return Act.IpHost;
                case "Client": return (title ?? "").StartsWith("SMTP clients", StringComparison.OrdinalIgnoreCase) ? Act.IpHost : Act.Keep;
                default: return HighlightKept.Contains(column ?? "") ? Act.Keep : Act.Drop;
            }
        }

        // ------------------------------------------------------------------ the plan of a dataset

        static Act[] Plan(Dataset d)
        {
            var plan = new Act[d.Columns.Count];
            for (int i = 0; i < plan.Length; i++) plan[i] = ActionOf(d, d.Columns[i]);
            return plan;
        }

        static Act ActionOf(Dataset d, Column c)
        {
            string cls = (c.Class ?? ColumnClass.None).ToLowerInvariant();
            switch (cls)
            {
                case ColumnClass.Account: return Act.Account;
                case ColumnClass.Address: return Act.Address;
                case ColumnClass.Ip: return Act.Ip;
                case ColumnClass.Device: return Act.Device;
                case ColumnClass.Host: return Act.Host;
                case ColumnClass.Domain: return Act.Domain;
                case ColumnClass.Connector: return Act.Connector;
                case ColumnClass.Subject: return Act.Drop;
                case ColumnClass.Text:
                    if (string.Equals(d.Name, "servers", StringComparison.OrdinalIgnoreCase) && string.Equals(c.Name, "Protocol detail", StringComparison.OrdinalIgnoreCase)) return Act.ProtocolDetailServers;
                    if (string.Equals(d.Name, "users", StringComparison.OrdinalIgnoreCase) && string.Equals(c.Name, "Protocol detail", StringComparison.OrdinalIgnoreCase)) return Act.ProtocolDetailUsers;
                    return Act.Drop;
                case ColumnClass.None:
                    HashSet<string> names;
                    if (!string.Equals(c.Kind, "steps", StringComparison.OrdinalIgnoreCase) && Reviewed.TryGetValue(d.Name ?? "", out names) && names.Contains(c.Name ?? "")) return Act.Keep;
                    throw new InvalidOperationException("The anonymised export stopped: the column '" + c.Name + "' of '" + d.Name + "' has no class and was not reviewed for it. No report was written.");
                default:
                    throw new InvalidOperationException("The anonymised export stopped: the column '" + c.Name + "' of '" + d.Name + "' has a class this build does not know. No report was written.");
            }
        }

        // ------------------------------------------------------------------ servers

        void LearnServers(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            Action<string> add = name =>
            {
                string n = (name ?? "").Trim();
                if (n.Length == 0) return;
                int dot = n.IndexOf('.');
                string shortName = dot > 0 && !IPAddress.TryParse(n, out _) ? n.Substring(0, dot) : n;
                if (!_servers.ContainsKey(shortName)) _servers[shortName] = shortName;
            };
            foreach (var s in q.ConfiguredServers ?? new string[0]) add(s);
            foreach (var s in q.Servers ?? new string[0]) add(s);
            foreach (var s in q.EdgeServers ?? new string[0]) add(s);
            foreach (var d in x.Sets)
            {
                if (d == null || (d.Name != "servers" && d.Name != "daily")) continue;
                int column = d.Columns.FindIndex(c => string.Equals(c.Name, "Server", StringComparison.OrdinalIgnoreCase));
                if (column < 0) continue;
                foreach (var row in d.Rows) if (column < row.Length) add(row[column] as string);
            }
        }

        string ServerSpelling(string name)
        {
            string s;
            return !string.IsNullOrEmpty(name) && _servers.TryGetValue(name, out s) ? s : null;
        }

        // ------------------------------------------------------------------ rows

        void Rewrite(ReportBuilder.ReportContext x, Dataset d, Act[] plan)
        {
            var fresh = x.Request.Scratch != null ? new ReportRows(x.Request.Scratch) : new ReportRows();
            var old = d.Rows;
            try
            {
                foreach (var row in Source(d, old)) fresh.Add(Transform(row, plan));
            }
            catch { fresh.Dispose(); throw; }
            d.Rows = fresh;
            old.Dispose();
        }

        IEnumerable<object[]> Source(Dataset d, ReportRows rows)
        {
            if (string.Equals(d.Name, "mailstatsdomains", StringComparison.OrdinalIgnoreCase) && _externalDomains == "Group") return GroupDomainRows(d, rows);
            return rows;
        }

        // The rows of the domains of the mail statistics with the external domains of each side folded into one row.
        IEnumerable<object[]> GroupDomainRows(Dataset d, ReportRows rows)
        {
            int side = Index(d, "Side"), own = Index(d, "Own"), messages = Index(d, "Messages"), share = Index(d, "Share (%)"), volume = Index(d, "Volume (bytes)"), refused = Index(d, "Refused"), domain = Index(d, "Domain");
            string current = null;
            long m = 0, v = 0, r = 0; double s = 0; bool any = false;
            Func<object[]> flush = () =>
            {
                var row = new object[d.Columns.Count];
                row[side] = current; row[domain] = ExternalLabel; row[own] = "no"; row[messages] = m; row[share] = Math.Round(s, 2); row[volume] = v; row[refused] = r;
                m = 0; v = 0; r = 0; s = 0; any = false;
                return row;
            };
            foreach (var row in rows)
            {
                string rowSide = row[side] as string;
                if (any && !string.Equals(rowSide, current, StringComparison.Ordinal)) yield return flush();
                current = rowSide;
                if (string.Equals(row[own] as string, "yes", StringComparison.OrdinalIgnoreCase)) { yield return row; continue; }
                string folded = (row[domain] as string ?? "").Trim().ToLowerInvariant();
                if (folded.Length > 0 && _domainsSeen.Add(folded)) AddSensitive(folded);
                any = true;
                m += AsLong(row[messages]); v += AsLong(row[volume]); r += AsLong(row[refused]); s += AsDouble(row[share]);
            }
            if (any) yield return flush();
        }

        static int Index(Dataset d, string name)
        {
            int i = d.Columns.FindIndex(c => string.Equals(c.Name, name, StringComparison.OrdinalIgnoreCase));
            if (i < 0) throw new InvalidOperationException("The anonymised export stopped: the dataset '" + d.Name + "' has no column '" + name + "'. No report was written.");
            return i;
        }

        static long AsLong(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        static double AsDouble(object v) { return v == null ? 0 : Convert.ToDouble(v, CultureInfo.InvariantCulture); }

        object[] Transform(object[] row, Act[] plan)
        {
            var result = new object[row.Length];
            for (int i = 0; i < row.Length; i++) result[i] = i < plan.Length ? Cell(plan[i], row[i]) : null;
            return result;
        }

        object Cell(Act act, object value)
        {
            if (value == null) return null;
            if (act == Act.Drop) return value is string[] ? new string[0] : null;
            if (act == Act.ProtocolDetailServers) return ProtocolDetail(value, 3, -1);
            if (act == Act.ProtocolDetailUsers) return ProtocolDetail(value, 5, 4);
            var text = value as string;
            if (act == Act.Keep)
            {
                if (text != null) { Keep(text); return text; }
                var kept = value as string[];
                if (kept != null) { foreach (var e in kept) if (e != null) Keep(e); return kept; }
                return value is TranscriptRef || value is object[] || value is IEnumerable<object[]> ? null : value;
            }
            if (text != null) return Each(act, text);
            var list = value as string[];
            if (list != null) return list.Select(e => e == null ? null : Each(act, e)).ToArray();
            return null;
        }

        /// <summary>One cell of a summary row of the e-mail.</summary>
        internal object Text(Act act, string value)
        {
            if (value == null) return null;
            if (act == Act.Drop) return "";
            if (act == Act.Keep) { Keep(value); return value; }
            return Each(act, value);
        }

        void Keep(string text)
        {
            if (text.Length == 0 || text.Length > 256) return;
            if (_kept.Count >= KeptLimit) { _keptSkipped++; return; }
            _kept.Add(text);
        }

        // A steps cell rebuilt from rows of the shape of its template; a row of another shape removes the cell. Protocol names are words, the server is a host.
        object ProtocolDetail(object value, int length, int hostAt)
        {
            IEnumerable<object> rows = value as IEnumerable<object[]>;
            if (rows == null) rows = value as object[];
            if (rows == null) return null;
            var result = new List<object[]>();
            foreach (var item in rows)
            {
                var row = item as object[];
                if (row == null || row.Length != length) return null;
                var copy = new object[length];
                for (int i = 0; i < length; i++)
                {
                    var s = row[i] as string;
                    if (i == 0) { if (s == null || !Regex.IsMatch(s, "^[A-Za-z0-9]{1,24}$", RegexOptions.CultureInvariant)) return null; copy[i] = s; }
                    else if (i == hostAt) copy[i] = s == null ? null : Each(Act.Host, s);
                    else if (row[i] == null || row[i] is long || row[i] is int || row[i] is double) copy[i] = row[i];
                    else return null;
                }
                result.Add(copy);
            }
            return result;
        }

        // ------------------------------------------------------------------ values

        /// <summary>The value with each of its items (separated by a comma, a semicolon or " > ", with the count that may follow) transformed.</summary>
        string Each(Act act, string text)
        {
            if (text.Length == 0) return text;
            // A value this long is not a list of names: it is one opaque pseudonym.
            if (text.Length > MaxItems) return Cached("object", text, v => Pseudo("object", v.ToLowerInvariant()));
            if (act == Act.IpHost) return Mixed(text);
            var parts = Separators.Split(text);
            for (int i = 0; i < parts.Length; i += 2)
            {
                string part = parts[i];
                string suffix = "";
                var count = CountSuffix.Match(part);
                if (count.Success && count.Groups["v"].Value.Length > 0) { part = count.Groups["v"].Value; suffix = count.Groups["n"].Value; }
                parts[i] = One(act, part) + suffix;
            }
            return string.Concat(parts);
        }

        string One(Act act, string value)
        {
            string t = value.Trim();
            if (t.Length == 0 || Markers.Contains(t)) return value;
            switch (act)
            {
                case Act.Account: return Account(t);
                case Act.Address: return Address(t);
                case Act.Ip: return Ip(t);
                case Act.Device: return Cached("device", t, v => Pseudo("device", v.ToLowerInvariant()));
                case Act.Host: return Host(t);
                case Act.Connector: return Connector(t);
                case Act.Domain: return DomainValue(t);
                default: throw new InvalidOperationException("The anonymised export stopped: an action it does not know. No report was written.");
            }
        }

        // "10.4.1.2 (host.example)": the address and the name of a client or a destination.
        string Mixed(string text)
        {
            var m = Composite.Match(text.Trim());
            if (!m.Success) return Cached("host", text.Trim(), v => Pseudo("host", v.ToLowerInvariant()));
            string result = One(Act.Ip, m.Groups["ip"].Value);
            if (m.Groups["host"].Success) result += " (" + Each(Act.Host, m.Groups["host"].Value) + ")";
            return result;
        }

        // The result for a value, computed once per value (not case sensitive); make gets the value as it was first written.
        string Cached(string cls, string value, Func<string, string> make)
        {
            string key = value.ToLowerInvariant();
            Dictionary<string, string> cache;
            if (!_cache.TryGetValue(cls, out cache)) _cache[cls] = cache = new Dictionary<string, string>(StringComparer.Ordinal);
            string result;
            if (cache.TryGetValue(key, out result)) return result;
            result = make(value);
            if (cache.Count >= CacheLimit) cache.Clear();
            cache[key] = result;
            return result;
        }

        string Account(string t)
        {
            if (t.IndexOf('@') > 0 && t.IndexOf('\\') < 0 && t.IndexOf(' ') < 0) return Address(t);
            return Cached("user", t, v => Pseudo("user", v.ToLowerInvariant()));
        }

        string Address(string t)
        {
            var angle = Angle.Match(t);
            if (angle.Success) { t = angle.Groups[1].Value.Trim(); if (t.Length == 0 || Markers.Contains(t)) return t; }
            return Cached("mbox", t, original =>
            {
                string v = original.ToLowerInvariant();
                int at = v.LastIndexOf('@');
                if (at <= 0 || at == v.Length - 1 || v.Any(char.IsWhiteSpace)) return Pseudo("addr", v);
                return Pseudo("mbox", v) + "@" + DomainOf(v.Substring(at + 1).TrimEnd('.'));
            });
        }

        string DomainValue(string t) { return Cached("domain", t, v => DomainOf(v.ToLowerInvariant())); }

        // An own domain is kept; an external one is grouped, pseudonymised or kept. The domain is in lower case.
        string DomainOf(string domain)
        {
            if (_externalDomains == "Group" && string.Equals(domain, ExternalLabel, StringComparison.OrdinalIgnoreCase)) return ExternalLabel;
            if (_rules.IsAcceptedDomain(domain) || _externalDomains == "Keep") return domain;
            if (_domainsSeen.Add(domain)) AddSensitive(domain);
            if (_externalDomains == "Group") return ExternalLabel;
            return Pseudo("domain", domain) + ".example";
        }

        // An IPv4 address (four numbers) or an IPv6 address, with the brackets, the port or the zone that may surround it.
        static bool TryAddress(string value, out IPAddress address)
        {
            address = null;
            string s = value.Trim();
            if (s.StartsWith("[", StringComparison.Ordinal))
            {
                int close = s.IndexOf(']');
                if (close < 0) return false;
                s = s.Substring(1, close - 1);
            }
            else if (s.IndexOf('.') > 0 && s.IndexOf(':') > 0 && s.IndexOf(':') == s.LastIndexOf(':')) s = s.Substring(0, s.IndexOf(':'));
            int scope = s.IndexOf('%');
            if (scope > 0) s = s.Substring(0, scope);
            if (s.IndexOf(':') < 0 && s.Count(c => c == '.') != 3) return false;
            return IPAddress.TryParse(s, out address);
        }

        string Ip(string t)
        {
            return Cached("ip", t, v =>
            {
                IPAddress address;
                if (!TryAddress(v, out address)) return Pseudo("ip", v.ToLowerInvariant());
                if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
                string full = address.ToString();
                bool v4 = address.AddressFamily == AddressFamily.InterNetwork;
                int bits = v4 ? _v4 : _v6, size = v4 ? 32 : 128;
                if (bits >= size) return full;
                AddSensitive(full);
                var bytes = address.GetAddressBytes();
                for (int i = 0; i < bytes.Length; i++)
                {
                    int keep = Math.Max(0, Math.Min(8, bits - i * 8));
                    bytes[i] = keep >= 8 ? bytes[i] : keep <= 0 ? (byte)0 : (byte)(bytes[i] & (0xFF << (8 - keep)));
                }
                return new IPAddress(bytes) + "/" + bits.ToString(CultureInfo.InvariantCulture);
            });
        }

        string Host(string t)
        {
            if (t.IndexOf('\\') > 0) return Connector(t);
            return Cached("host", t, original =>
            {
                IPAddress address;
                if (TryAddress(original, out address)) return Ip(original);
                string v = original.ToLowerInvariant();
                string known = ServerSpelling(v);
                if (known != null) return known;
                int dot = v.IndexOf('.');
                if (dot > 0) { known = ServerSpelling(v.Substring(0, dot)); if (known != null) return known; }
                return Pseudo("host", v);
            });
        }

        // "SERVER\Name": the server is kept when it is collected, and the name when it is a default connector of Exchange.
        string Connector(string t)
        {
            return Cached("connector", t, v =>
            {
                int slash = v.IndexOf('\\');
                string server = slash > 0 ? v.Substring(0, slash) : null, name = slash > 0 ? v.Substring(slash + 1) : v, spelling = null;
                if (server != null)
                {
                    spelling = ServerSpelling(server);
                    if (spelling == null && server.IndexOf('.') > 0) spelling = ServerSpelling(server.Substring(0, server.IndexOf('.')));
                    if (spelling == null) return Pseudo("connector", v.ToLowerInvariant());
                }
                return (spelling != null ? spelling + "\\" : "") + (KnownConnector(name) ? name : Pseudo("connector", name.ToLowerInvariant()));
            });
        }

        bool KnownConnector(string name)
        {
            if (ConnectorFixed.Any(f => string.Equals(f, name, StringComparison.OrdinalIgnoreCase))) return true;
            var m = ConnectorKnown.Match(name);
            return m.Success && ServerSpelling(m.Groups["s"].Value.Trim()) != null;
        }

        // ------------------------------------------------------------------ pseudonyms and the values they stand for

        string Pseudo(string prefix, string canonical)
        {
            byte[] h = HMACSHA256.HashData(_key, Encoding.UTF8.GetBytes(prefix + "\0" + canonical));
            ulong tail = ((ulong)h[0] << 32) | ((ulong)h[1] << 24) | ((ulong)h[2] << 16) | ((ulong)h[3] << 8) | h[4];
            ulong check = BitConverter.ToUInt64(h, 8), stored;
            long slot = ((long)Namespaces[prefix] << 40) | (long)tail;
            if (_seen.TryGetValue(slot, out stored))
            {
                // The same short name for two values: the second one takes a longer name (the same value always gets the same name inside one export).
                if (stored != check) { _collisions++; AddSensitive(canonical); return prefix + "-" + Hex(h, 8); }
            }
            else
            {
                _seen[slot] = check;
                long n; _distinct.TryGetValue(prefix, out n); _distinct[prefix] = n + 1;
                AddSensitive(canonical);
            }
            return prefix + "-" + Hex(h, 5);
        }

        static string Hex(byte[] bytes, int count) { return Convert.ToHexString(bytes, 0, count).ToLowerInvariant(); }

        ulong Token(string lower) { return BitConverter.ToUInt64(HMACSHA256.HashData(_key, Encoding.UTF8.GetBytes("tok\0" + lower)), 0); }

        // The values that were replaced, by their keyed hash: a text that is kept must not hold one.
        void AddSensitive(string value)
        {
            string lower = value.Trim().ToLowerInvariant();
            if (lower.Length >= 4) _sensitive.Add(Token(lower));
        }

        bool IsSensitive(string value)
        {
            string lower = value.Trim().ToLowerInvariant();
            return lower.Length >= 4 && _sensitive.Contains(Token(lower));
        }

        bool Holds(string text)
        {
            if (string.IsNullOrEmpty(text)) return false;
            if (IsSensitive(text)) return true;
            foreach (var token in text.Split(SentenceBreaks, StringSplitOptions.RemoveEmptyEntries))
            {
                string t = token.Trim('.', ':', '!', '?', '=');
                if (t.Length >= 4 && IsSensitive(t)) return true;
            }
            return false;
        }

        // ------------------------------------------------------------------ the rest of the result

        void RewriteFailures(ReportBuilder.ReportContext x)
        {
            foreach (var d in x.Sets)
            {
                if (d == null || d.FailureSample == null || d.FailureSample.Count == 0) continue;
                var plan = Plan(d);
                for (int i = 0; i < d.FailureSample.Count; i++) d.FailureSample[i] = Transform(d.FailureSample[i], plan);
            }
        }

        // The rows of the servers dataset kept for the e-mail: only a row of the known shape is kept.
        void RewriteServerRows(ReportBuilder.ReportContext x)
        {
            var rows = x.Result.ServerRows;
            if (rows == null) return;
            var plan = new Act[ReportBuilder.ServerColumns.Length];
            for (int i = 0; i < plan.Length; i++)
            {
                var p = ReportBuilder.ServerColumns[i].Split(':');
                plan[i] = ActionOf(new Dataset("servers", "Servers"), new Column(p[0], p[1]) { Class = ColumnClasses.Of("servers", p[0]) });
            }
            for (int i = 0; i < rows.Count; i++)
            {
                if (rows[i].Length != plan.Length) { rows.Clear(); return; }
                rows[i] = Transform(rows[i], plan);
            }
        }

        void RewriteRequest(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            q.Users = (q.Users ?? new string[0]).Select(u => string.IsNullOrWhiteSpace(u) ? u : Each(Act.Account, u)).ToArray();
        }

        // ------------------------------------------------------------------ ext

        void RewriteExt(ReportBuilder.ReportContext x)
        {
            foreach (var module in x.Ext.Keys.ToList())
            {
                JsonNode node = JsonSerializer.SerializeToNode(x.Ext[module]);
                x.Ext[module] = Walk(node, module);
            }
        }

        JsonNode Walk(JsonNode node, string path)
        {
            if (node == null) return null;
            var obj = node as JsonObject;
            if (obj != null)
            {
                var result = new JsonObject();
                foreach (var pair in obj) result[pair.Key] = Walk(pair.Value, path + "/" + pair.Key);
                return result;
            }
            var array = node as JsonArray;
            if (array != null)
            {
                var result = new JsonArray();
                foreach (var item in Items(array, path)) result.Add(Walk(item, path + "[]"));
                return result;
            }
            string text;
            if (node is JsonValue && ((JsonValue)node).TryGetValue(out text)) return ExtString(path, text);
            return node.DeepClone();
        }

        // The domains of the mail statistics with the external ones folded into one item when the export groups them.
        IEnumerable<JsonNode> Items(JsonArray array, string path)
        {
            bool domains = path == "mailStatistics/domains/sender" || path == "mailStatistics/domains/recipient";
            if (!domains || _externalDomains != "Group") return array;
            return Fold(array);
        }

        IEnumerable<JsonNode> Fold(JsonArray array)
        {
            long messages = 0, bytes = 0, refused = 0; double share = 0; bool any = false;
            foreach (var item in array)
            {
                var o = item as JsonObject;
                if (o == null || o["own"] == null || o["messages"] == null) throw new InvalidOperationException("The anonymised export stopped: the domains of the mail statistics are not in the shape it knows. No report was written.");
                if (o["own"].GetValue<bool>()) { yield return item.DeepClone(); continue; }
                string folded = o["domain"] == null ? "" : o["domain"].ToString().Trim().ToLowerInvariant();
                if (folded.Length > 0 && _domainsSeen.Add(folded)) AddSensitive(folded);
                any = true;
                messages += o["messages"].GetValue<long>();
                bytes += o["bytes"] == null ? 0 : o["bytes"].GetValue<long>();
                refused += o["refused"] == null ? 0 : o["refused"].GetValue<long>();
                share += o["share"] == null ? 0 : o["share"].GetValue<double>();
            }
            if (any) yield return new JsonObject { ["domain"] = ExternalLabel, ["own"] = false, ["messages"] = messages, ["share"] = Math.Round(share, 4), ["bytes"] = bytes, ["refused"] = refused };
        }

        JsonNode ExtString(string path, string text)
        {
            Field field;
            if (!ExtFields.TryGetValue(path, out field))
            {
                int slash = path.LastIndexOf('/');
                if (slash < 0 || !ExtSuffixes.TryGetValue(path.Substring(slash + 1), out field))
                    throw new InvalidOperationException("The anonymised export stopped: the report description holds text at '" + path + "' and no class is declared for it. No report was written.");
            }
            switch (field)
            {
                case Field.Text: return null;
                case Field.Vocabulary: case Field.Sentence: _keptText.Add(new KeyValuePair<string, string>(path, text)); return text;
                case Field.Host: return Each(Act.Host, text);
                case Field.Ip: return Each(Act.Ip, text);
                case Field.Connector: return Each(Act.Connector, text);
                case Field.Address: return Each(Act.Address, text);
                case Field.Account: return Each(Act.Account, text);
                case Field.Domain: return Each(Act.Domain, text);
                case Field.NextHop: return NextHop(text);
                case Field.Computer: return text.Trim().Length == 0 ? text : Cached("computer", text, v => Pseudo("computer", v.ToLowerInvariant()));
                case Field.ObjectName: return text.Trim().Length == 0 ? text : Cached("object", text, v => Pseudo("object", v.ToLowerInvariant()));
                case Field.TaskName:
                    return text.StartsWith("Exchange Log Report", StringComparison.OrdinalIgnoreCase) ? text : Cached("task", text, v => Pseudo("task", v.ToLowerInvariant()));
                default: throw new InvalidOperationException("The anonymised export stopped: a field class it does not know. No report was written.");
            }
        }

        // The next hop of a queue is a domain, a host or an address literal.
        string NextHop(string text)
        {
            string t = text.Trim();
            if (t.Length == 0) return text;
            IPAddress address;
            if (TryAddress(t, out address)) return Each(Act.Ip, text);
            string known = ServerSpelling(t);
            if (known != null) return known;
            string lower = t.ToLowerInvariant().TrimEnd('.');
            if (_externalDomains == "Keep" || _ownDomains.Contains(lower)) return lower;
            return _rules.IsAcceptedDomain(lower) ? Each(Act.Host, text) : Each(Act.Domain, text);
        }

        // ------------------------------------------------------------------ checks and statement

        // Nothing that is kept may equal a value that was replaced: the cells of the columns without a personal class, the notes and the texts of the description.
        void Check(ReportBuilder.ReportContext x)
        {
            foreach (var text in _kept)
                if (IsSensitive(text)) throw new InvalidOperationException("The anonymised export stopped: a value kept in a column without a personal class is one that is replaced elsewhere. No report was written.");
            foreach (var pair in _keptText)
                if (Holds(pair.Value)) throw new InvalidOperationException("The anonymised export stopped: the text at '" + pair.Key + "' of the report description holds a personal value. No report was written.");
            foreach (var note in x.Result.Notes)
                if (Holds(note)) throw new InvalidOperationException("The anonymised export stopped: a note of the report holds a personal value. No report was written.");
            if (Holds(x.Request.Title)) throw new InvalidOperationException("The anonymised export stopped: the title of the report holds a personal value. No report was written.");
        }

        string Statement()
        {
            var sb = new StringBuilder();
            sb.Append("Anonymised export. Account names, mailboxes, e-mail addresses and device identifiers are replaced by pseudonyms (user-, mbox- and device- followed by letters and digits) ");
            sb.Append("made with a secret key: the same value gets the same pseudonym in every table of this report. ");
            sb.Append(_keyMode == "PerExport" ? "The key was made for this export and is kept nowhere, so another export of the same data gets other pseudonyms. "
                : "The key comes from the key file of the installation (key " + _keyId + "): another export made with the same key gets the same pseudonyms. ");
            sb.Append("Client addresses are cut to their network (/" + _v4.ToString(CultureInfo.InvariantCulture) + " for IPv4, /" + _v6.ToString(CultureInfo.InvariantCulture) + " for IPv6). ");
            sb.Append(_externalDomains == "Group" ? "Domains that are not yours are grouped as \"" + ExternalLabel + "\". "
                : _externalDomains == "Pseudonym" ? "Domains that are not yours are replaced by pseudonyms (domain-... .example). " : "Domains that are not yours are kept as they are. ");
            sb.Append("Names of servers you collect and the default connectors of Exchange are kept; other hosts and connectors are pseudonyms. ");
            sb.Append("Subjects, message identifiers, user agents, error texts, timelines, routes, chronologies and transcripts are removed. Counts, times, protocols and client versions are kept.");
            return sb.ToString();
        }

        void Describe(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            string statement = Statement();
            x.Result.Notes.Insert(0, statement);
            var pseudonyms = new JsonObject();
            foreach (var pair in _distinct.OrderBy(p => p.Key, StringComparer.Ordinal)) pseudonyms[pair.Key] = pair.Value;
            x.Ext["anonymised"] = new JsonObject
            {
                ["available"] = true,
                ["version"] = 1,
                ["method"] = "HMAC-SHA256",
                ["keyMode"] = _keyMode,
                ["keyId"] = _keyId,
                ["externalDomains"] = _externalDomains,
                ["ipv4Bits"] = _v4,
                ["ipv6Bits"] = _v6,
                ["statement"] = statement,
                ["pseudonyms"] = pseudonyms,
                ["longerNames"] = _collisions,
                ["checkedValues"] = (long)_kept.Count,
                ["checkSkipped"] = _keptSkipped
            };
            string prefix = string.IsNullOrWhiteSpace(q.FilePrefix) ? "ExchangeLogs" : q.FilePrefix;
            string path = Path.Combine(q.OutputFolder, prefix + "-Anonymisation.txt");
            File.WriteAllText(path, statement + "\r\n", new UTF8Encoding(false));
            x.Result.Files.Add(new ReportFile { Path = path, Dataset = "anonymisation", Rows = 0, Bytes = new FileInfo(path).Length });
        }
    }
}
