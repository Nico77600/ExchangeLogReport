// =============================================================================
//  Exchange Log Report - engine, directory objects known from the Discover snapshots
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  Transport rules, Send connectors and Edge Transport servers as the Discover mode recorded them, so that a result can name the rule or the
//  connector behind it. -Mode Discover never opens the database: it writes a dated snapshot file (config\discovery\ExchangeLogReport.directory.
//  <yyyyMMddTHHmmssZ>.json) and the next collection imports the files newer than the last one imported (DiscoverDirectory.Import). Each
//  snapshot is one row of discover_snapshot; each object is one row of discover_object keyed by its kind and its GUID (an Edge Transport server
//  has no identifier in the snapshot: its upper-case name is the key), updated by every snapshot that lists it. A renamed object keeps its row and
//  its history of names; an object that a later snapshot does not list keeps its row and its last known name with the date of the last snapshot
//  that listed it.
//
//  A kind that is absent from a snapshot could not be read (a command the account may not run): the objects of the earlier snapshots are kept
//  as they are. A kind that is an empty list was read and is empty.
//
//  Until a snapshot is read the lookup is empty: nothing is known, nothing is named. An object that is not current (absent from the latest
//  snapshot) is shown with its last known name and its date; "Sent to Edge" and "sent outside" are never decided from an object missing from
//  the latest snapshot without the detail line saying so.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    internal sealed class DirectoryConnector
    {
        public string Guid, Name;
        public bool Enabled, DnsRouting, Current;
        public string[] SmartHosts, AddressSpaces, SourceServers;
        public long AsOfMs;
    }

    /// <summary>An Edge Transport server of the organization as Discover recorded it.</summary>
    internal sealed class DirectoryEdge
    {
        public string Name, Fqdn, Site;
        public string[] Addresses;
        /// <summary>Listed by the latest snapshot.</summary>
        public bool Current;
        /// <summary>When the latest snapshot that listed it was taken.</summary>
        public long AsOfMs;
    }

    internal static class DirectoryKinds
    {
        internal const string TransportRule = "TransportRule", SendConnector = "SendConnector", EdgeServer = "EdgeServer";
        internal static readonly string[] All = { TransportRule, SendConnector, EdgeServer };

        /// <summary>The words of the snapshot file for each kind, in the order of the kinds.</summary>
        internal static readonly string[] Properties = { "transportRules", "sendConnectors", "edgeServers" };

        /// <summary>The kind a caller of NoteSeen means, or null.</summary>
        internal static string FromCaller(string kind)
        {
            if (kind == null) return null;
            string k = kind.Replace(" ", "").Replace("-", "").Replace("_", "").ToLowerInvariant();
            if (k == "rule" || k == "transportrule") return TransportRule;
            if (k == "connector" || k == "sendconnector") return SendConnector;
            return null;
        }
    }

    /// <summary>The sentences of the approved wording that name a directory object, for the callers that build a detail line.</summary>
    internal static class DirectoryText
    {
        internal static string AsKnownOn(string kind, string name, long asOfMs)
        {
            string date = DirectoryLookup.DateText(asOfMs);
            if (kind == DirectoryKinds.SendConnector) return "Connector \"" + name + "\" as known on " + date + ": run Discover again.";
            return "Transport rule \"" + name + "\" as known on " + date + ".";
        }

        internal static string UnknownRule(string identifier) { return "Rejected by a transport rule (identifier " + identifier + ")."; }
    }

    internal sealed class DirectoryLookup
    {
        /// <summary>The lookup of the latest snapshots of a database; empty when no snapshot was ever imported.</summary>
        internal static DirectoryLookup Read(Store store)
        {
            return store == null ? new DirectoryLookup() : ReadFrom(sql => store.Command(sql));
        }

        /// <summary>The lookup of the latest snapshots of a database read through the statements of its owner (the report's store, the portal's read connection).</summary>
        internal static DirectoryLookup ReadFrom(Func<string, SqliteCommand> command)
        {
            var lookup = new DirectoryLookup();
            if (command == null) return lookup;
            try { lookup.Load(command); }
            catch (Exception error)
            {
                lookup = new DirectoryLookup();
                lookup.LoadError = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
            }
            return lookup;
        }

        /// <summary>When the latest snapshot was taken; 0 when there is none.</summary>
        internal long LastSnapshotMs;

        /// <summary>Why the snapshots could not be read (the lookup is then empty); null when they could.</summary>
        internal string LoadError;

        /// <summary>The kinds the latest snapshot could read, null when the snapshot does not say.</summary>
        internal string[] KindsRead;

        sealed class RuleEntry { public string Name; public long AsOfMs; public bool Current; }
        sealed class Previous { public string Name; public long UntilMs; }

        readonly Dictionary<string, RuleEntry> _rules = new Dictionary<string, RuleEntry>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<string, DirectoryConnector> _connectorsByGuid = new Dictionary<string, DirectoryConnector>(StringComparer.OrdinalIgnoreCase);
        readonly Dictionary<string, DirectoryConnector> _connectorsByName = new Dictionary<string, DirectoryConnector>(StringComparer.OrdinalIgnoreCase);
        readonly List<DirectoryEdge> _edges = new List<DirectoryEdge>();
        readonly HashSet<string> _seenConnectors = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        readonly HashSet<string> _seenRules = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        readonly object _gate = new object();

        /// <summary>At most this many names and identifiers are remembered by NoteSeen.</summary>
        internal const int MaxSeen = 10000;

        /// <summary>The Send connectors Exchange creates by itself: they are not listed by Get-SendConnector, so the logs naming them prove nothing about the snapshot.</summary>
        static readonly Regex ImplicitConnector = new Regex(@"^(Intra-Organization SMTP Send Connector$|Client Proxy |Inbound Proxy )", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        internal static string DateText(long ms)
        {
            if (ms <= 0) return "";
            return DateTimeOffset.FromUnixTimeMilliseconds(ms).UtcDateTime.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        }

        // ------------------------------------------------------------------ loading

        void Load(Func<string, SqliteCommand> command)
        {
            foreach (string table in new[] { "discover_snapshot", "discover_object" })
                using (var c = command("SELECT 1 FROM sqlite_master WHERE type='table' AND name='" + table + "';"))
                    if (c.ExecuteScalar() == null) return;
            var taken = new Dictionary<long, long>();
            long newest = 0;
            string origin = null;
            using (var c = command("SELECT id, taken_ms, origin FROM discover_snapshot ORDER BY id;"))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    long id = r.GetInt64(0);
                    taken[id] = r.GetInt64(1);
                    if (id >= newest) { newest = id; LastSnapshotMs = r.GetInt64(1); origin = r.IsDBNull(2) ? null : r.GetString(2); }
                }
            if (newest == 0) return;
            KindsRead = DiscoverDirectory.KindsOfOrigin(origin);

            var previousNames = new Dictionary<DirectoryConnector, List<Previous>>();
            using (var c = command("SELECT kind, guid, name, data, last_snapshot FROM discover_object;"))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    string kind = r.GetString(0), guid = r.GetString(1);
                    string name = r.IsDBNull(2) ? "" : r.GetString(2);
                    string data = r.IsDBNull(3) ? null : r.GetString(3);
                    long last = r.GetInt64(4);
                    bool current = last == newest;
                    long asOf;
                    if (!taken.TryGetValue(last, out asOf)) asOf = 0;
                    JsonDocument document = null;
                    try
                    {
                        if (!string.IsNullOrEmpty(data)) { try { document = JsonDocument.Parse(data); } catch (JsonException) { document = null; } }
                        JsonElement root = document != null && document.RootElement.ValueKind == JsonValueKind.Object ? document.RootElement : default(JsonElement);
                        bool hasData = document != null && root.ValueKind == JsonValueKind.Object;
                        if (string.Equals(kind, DirectoryKinds.TransportRule, StringComparison.OrdinalIgnoreCase))
                            _rules[guid] = new RuleEntry { Name = name, AsOfMs = asOf, Current = current };
                        else if (string.Equals(kind, DirectoryKinds.SendConnector, StringComparison.OrdinalIgnoreCase))
                        {
                            var connector = new DirectoryConnector
                            {
                                Guid = guid, Name = name, Current = current, AsOfMs = asOf,
                                Enabled = !hasData || Bool(root, "enabled", true), DnsRouting = hasData && Bool(root, "dnsRouting", false),
                                SmartHosts = hasData ? Strings(root, "smartHosts") : new string[0],
                                AddressSpaces = hasData ? Strings(root, "addressSpaces") : new string[0],
                                SourceServers = hasData ? Strings(root, "sourceServers") : new string[0]
                            };
                            _connectorsByGuid[guid] = connector;
                            previousNames[connector] = hasData ? PreviousNames(root) : new List<Previous>();
                        }
                        else if (string.Equals(kind, DirectoryKinds.EdgeServer, StringComparison.OrdinalIgnoreCase))
                        {
                            var addresses = new List<string>();
                            if (hasData) foreach (string a in Strings(root, "addresses")) { IPAddress ip; string key = HostKey(a, out ip); if (key.Length > 0) addresses.Add(key); }
                            _edges.Add(new DirectoryEdge
                            {
                                Name = name.Length > 0 ? name : guid, Fqdn = hasData ? Text(root, "fqdn") : "", Site = hasData ? Text(root, "site") : "",
                                Addresses = addresses.ToArray(), Current = current, AsOfMs = asOf
                            });
                        }
                    }
                    finally { if (document != null) document.Dispose(); }
                }

            // A connector is found by its current name first; the names it had before are only a fallback, so a name that another connector holds now wins.
            foreach (var connector in _connectorsByGuid.Values) AddByName(connector.Name, connector);
            foreach (var pair in previousNames)
                foreach (var p in pair.Value) AddByName(p.Name, pair.Key, false);
        }

        void AddByName(string name, DirectoryConnector connector) { AddByName(name, connector, true); }

        void AddByName(string name, DirectoryConnector connector, bool replaceWorse)
        {
            if (string.IsNullOrEmpty(name)) return;
            DirectoryConnector existing;
            if (!_connectorsByName.TryGetValue(name, out existing)) { _connectorsByName[name] = connector; return; }
            if (!replaceWorse || ReferenceEquals(existing, connector)) return;
            bool better = (connector.Current && !existing.Current) || (connector.Current == existing.Current && connector.AsOfMs > existing.AsOfMs);
            if (better) _connectorsByName[name] = connector;
        }

        static bool Bool(JsonElement o, string name, bool fallback)
        {
            foreach (var p in o.EnumerateObject())
                if (string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase))
                    return p.Value.ValueKind == JsonValueKind.True ? true : p.Value.ValueKind == JsonValueKind.False ? false : fallback;
            return fallback;
        }

        static string Text(JsonElement o, string name)
        {
            foreach (var p in o.EnumerateObject())
                if (string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase) && p.Value.ValueKind == JsonValueKind.String) return p.Value.GetString() ?? "";
            return "";
        }

        static string[] Strings(JsonElement o, string name)
        {
            var list = new List<string>();
            foreach (var p in o.EnumerateObject())
                if (string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase) && p.Value.ValueKind == JsonValueKind.Array)
                    foreach (var e in p.Value.EnumerateArray())
                        if (e.ValueKind == JsonValueKind.String) list.Add(e.GetString() ?? "");
            return list.ToArray();
        }

        static List<Previous> PreviousNames(JsonElement o)
        {
            var list = new List<Previous>();
            foreach (var p in o.EnumerateObject())
                if (string.Equals(p.Name, "previousNames", StringComparison.OrdinalIgnoreCase) && p.Value.ValueKind == JsonValueKind.Array)
                    foreach (var e in p.Value.EnumerateArray())
                        if (e.ValueKind == JsonValueKind.Object)
                        {
                            long until = 0;
                            foreach (var q in e.EnumerateObject())
                                if (string.Equals(q.Name, "untilMs", StringComparison.OrdinalIgnoreCase) && q.Value.ValueKind == JsonValueKind.Number) q.Value.TryGetInt64(out until);
                            list.Add(new Previous { Name = Text(e, "name"), UntilMs = until });
                        }
            return list;
        }

        /// <summary>The names an object had before, newest first, as its data holds them (used by the import).</summary>
        internal static List<KeyValuePair<string, long>> PreviousNamesOf(string data)
        {
            var result = new List<KeyValuePair<string, long>>();
            if (string.IsNullOrEmpty(data)) return result;
            try
            {
                using (var document = JsonDocument.Parse(data))
                    if (document.RootElement.ValueKind == JsonValueKind.Object)
                        foreach (var p in PreviousNames(document.RootElement)) result.Add(new KeyValuePair<string, long>(p.Name, p.UntilMs));
            }
            catch (JsonException) { }
            return result;
        }

        // ------------------------------------------------------------------ names

        /// <summary>Normal form of a rule or connector identifier: lower-case "D" format when it is a GUID (braces and case ignored), the trimmed text otherwise.</summary>
        internal static string NormalGuid(string value)
        {
            if (value == null) return "";
            string t = value.Trim();
            Guid g;
            if (Guid.TryParse(t, out g)) return g.ToString("D", CultureInfo.InvariantCulture);
            return t;
        }

        /// <summary>The name of a transport rule from its identifier. True also for a rule that the latest snapshot no longer lists: current is then false and asOfMs is the date of the last snapshot that listed it.</summary>
        internal bool TryRule(string guid, out string name, out long asOfMs, out bool current)
        {
            name = null; asOfMs = 0; current = false;
            RuleEntry rule;
            if (string.IsNullOrWhiteSpace(guid) || !_rules.TryGetValue(NormalGuid(guid), out rule)) return false;
            name = rule.Name; asOfMs = rule.AsOfMs; current = rule.Current;
            return true;
        }

        /// <summary>
        /// A Send connector by its GUID, its name or a name it had before (not case sensitive). True also for a connector that the latest snapshot no
        /// longer lists: its Current is then false and AsOfMs is the date of the last snapshot that listed it.
        /// </summary>
        internal bool TrySendConnector(string nameOrGuid, out DirectoryConnector connector)
        {
            connector = null;
            if (string.IsNullOrWhiteSpace(nameOrGuid)) return false;
            string key = nameOrGuid.Trim();
            if (_connectorsByGuid.TryGetValue(NormalGuid(key), out connector)) return true;
            return _connectorsByName.TryGetValue(key, out connector);
        }

        /// <summary>An Edge Transport server of the organization recorded by Discover and still listed by the latest snapshot. A server that is not listed any more is not an Edge (use TryEdge to say so).</summary>
        internal bool IsEdge(string hostOrAddress)
        {
            DirectoryEdge edge;
            return TryEdge(hostOrAddress, out edge) && edge.Current;
        }

        /// <summary>The Edge Transport server recorded under a name, an FQDN or an address; Current tells whether the latest snapshot still lists it.</summary>
        internal bool TryEdge(string hostOrAddress, out DirectoryEdge edge)
        {
            edge = null;
            IPAddress ip;
            string key = HostKey(hostOrAddress, out ip);
            if (key.Length == 0) return false;
            foreach (var e in _edges)
            {
                if (!Matches(e, key, ip)) continue;
                if (edge == null || (e.Current && !edge.Current) || (e.Current == edge.Current && e.AsOfMs > edge.AsOfMs)) edge = e;
            }
            return edge != null;
        }

        /// <summary>When a host was last listed as an Edge Transport server by a snapshot that is not the latest one (UTC milliseconds); 0 when the latest snapshot lists it or none ever did.</summary>
        internal long EdgeAsOf(string hostOrAddress)
        {
            DirectoryEdge edge;
            return TryEdge(hostOrAddress, out edge) && !edge.Current ? edge.AsOfMs : 0;
        }

        static bool Matches(DirectoryEdge e, string key, IPAddress ip)
        {
            if (ip != null) return e.Addresses.Contains(key, StringComparer.Ordinal);
            if (string.Equals(e.Name, key, StringComparison.OrdinalIgnoreCase)) return true;
            if (e.Fqdn.Length > 0)
            {
                string fqdn = e.Fqdn.TrimEnd('.');
                if (string.Equals(fqdn, key, StringComparison.OrdinalIgnoreCase)) return true;
                // A short name is the first label of the FQDN; a name with dots matches only the whole FQDN.
                if (key.IndexOf('.') < 0 && string.Equals(fqdn.Split('.')[0], key, StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }

        /// <summary>
        /// Normal form of a host name or an address as a log shows it: "[192.0.2.10]:25", "edge01.contoso.example.", "EDGE01". An address comes out in its
        /// canonical text (ip is set); a name comes out in lower case.
        /// </summary>
        internal static string HostKey(string text, out IPAddress ip)
        {
            ip = null;
            if (string.IsNullOrWhiteSpace(text)) return "";
            string t = text.Trim();
            if (t.Length > 512) return "";
            if (t[0] == '[')
            {
                int close = t.IndexOf(']');
                if (close < 0) return "";
                t = t.Substring(1, close - 1);
            }
            else
            {
                int colon = t.IndexOf(':');
                if (colon > 0 && t.IndexOf(':', colon + 1) < 0 && t.Substring(colon + 1).All(ch => ch >= '0' && ch <= '9')) t = t.Substring(0, colon);
            }
            t = t.TrimEnd('.');
            bool looksLikeAddress = t.IndexOf(':') >= 0 || (t.Count(ch => ch == '.') == 3 && t.All(ch => (ch >= '0' && ch <= '9') || ch == '.'));
            IPAddress parsed;
            if (looksLikeAddress && IPAddress.TryParse(t, out parsed))
            {
                if (parsed.AddressFamily == System.Net.Sockets.AddressFamily.InterNetworkV6 && parsed.IsIPv4MappedToIPv6) parsed = parsed.MapToIPv4();
                ip = parsed;
                return parsed.ToString();
            }
            return t.ToLowerInvariant();
        }

        // ------------------------------------------------------------------ what the logs show

        /// <summary>Notes a connector name or a rule identifier met in the logs ("connector" or "rule"). The Send connectors of Exchange itself are not noted.</summary>
        internal void NoteSeen(string kind, string value)
        {
            string k = DirectoryKinds.FromCaller(kind);
            if (k == null || string.IsNullOrWhiteSpace(value)) return;
            string v = k == DirectoryKinds.TransportRule ? NormalGuid(value) : value.Trim();
            if (v.Length == 0 || v.Length > 512) return;
            if (k == DirectoryKinds.SendConnector && ImplicitConnector.IsMatch(v)) return;
            lock (_gate)
            {
                var set = k == DirectoryKinds.SendConnector ? _seenConnectors : _seenRules;
                if (set.Count < MaxSeen) set.Add(v);
            }
        }

        /// <summary>What the logs showed that the snapshots do not know at all (an object that a snapshot once listed is known, current or not); nothing while no snapshot was imported.</summary>
        internal IReadOnlyCollection<string> UnknownSeen { get { return UnknownOf(true, true); } }

        internal string[] UnknownConnectors { get { return UnknownOf(true, false).ToArray(); } }

        internal string[] UnknownRules { get { return UnknownOf(false, true).ToArray(); } }

        List<string> UnknownOf(bool connectors, bool rules)
        {
            var list = new List<string>();
            if (LastSnapshotMs <= 0) return list;
            lock (_gate)
            {
                if (connectors)
                    foreach (string name in _seenConnectors)
                    {
                        DirectoryConnector c;
                        if (!_connectorsByGuid.TryGetValue(NormalGuid(name), out c) && !_connectorsByName.TryGetValue(name, out c)) list.Add(name);
                    }
                if (rules)
                    foreach (string id in _seenRules)
                        if (!_rules.ContainsKey(id)) list.Add(id);
            }
            list.Sort(StringComparer.Ordinal);
            return list;
        }
    }

    /// <summary>What an import of the snapshot files did.</summary>
    public sealed class DirectoryImportResult
    {
        /// <summary>Snapshots written to the database by this call.</summary>
        public int Imported;
        /// <summary>Files looked at and left alone (already imported, older than the last snapshot, or not valid).</summary>
        public int Skipped;
        /// <summary>When the latest snapshot of the database was taken (0 when there is none).</summary>
        public long LastSnapshotMs;
        /// <summary>One line per event, "INFO|text" or "WARN|text", for the collection log and the console.</summary>
        public string[] Messages = new string[0];
    }

    /// <summary>The state of the Discover knowledge of a database, for -Mode Status and the report header.</summary>
    public sealed class DirectoryStatus
    {
        public bool HasSnapshot;
        public long LastSnapshotMs;
        /// <summary>Whole days between the latest snapshot and now (-1 when there is none).</summary>
        public int AgeDays = -1;
        /// <summary>The latest snapshot is older than the limit.</summary>
        public bool Stale;
        /// <summary>Connector names and rule identifiers the logs show and no snapshot knows.</summary>
        public string[] Unknown = new string[0];
        /// <summary>Kinds the latest snapshot could not read: "transport rules", "Send connectors", "Edge servers".</summary>
        public string[] NotRead = new string[0];
        /// <summary>The warnings of the approved wording, in the order to show them; empty when the knowledge is complete and recent.</summary>
        public string[] Warnings = new string[0];

        /// <summary>The "discover" object of the health JSON (host to engine contract): lastUtc, ageDays, stale, unknown.</summary>
        public string ToJson()
        {
            using (var stream = new MemoryStream())
            {
                using (var w = new Utf8JsonWriter(stream))
                {
                    w.WriteStartObject();
                    if (HasSnapshot) w.WriteString("lastUtc", DateTimeOffset.FromUnixTimeMilliseconds(LastSnapshotMs).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture));
                    else w.WriteNull("lastUtc");
                    if (HasSnapshot) w.WriteNumber("ageDays", AgeDays); else w.WriteNull("ageDays");
                    w.WriteBoolean("stale", Stale);
                    w.WriteStartArray("unknown");
                    foreach (string u in Unknown) w.WriteStringValue(u);
                    w.WriteEndArray();
                    w.WriteEndObject();
                }
                return Encoding.UTF8.GetString(stream.ToArray());
            }
        }
    }

    /// <summary>The import of the Discover snapshot files at a collection, and the state of what Discover knows. Public: the host calls it.</summary>
    public static class DiscoverDirectory
    {
        /// <summary>The command a warning tells to run again.</summary>
        public const string DiscoverCommand = ".\\Run-Collector.cmd -Mode Discover";

        internal const long MaxFileBytes = 16L * 1024 * 1024;
        internal const int MaxObjectsPerKind = 20000, MaxNameChars = 512, MaxListItems = 100, MaxListItemChars = 256, MaxPreviousNames = 10, MaxSeenRows = 200000;
        const long DayMs = 86400000L;

        static readonly Regex FileNameRx = new Regex(@"^ExchangeLogReport\.directory\.(\d{8}T\d{6}Z)\.json$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);
        static readonly Regex RuleIdRx = new Regex(@"ruleId=([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);
        static readonly Regex AnyGuidRx = new Regex(@"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", RegexOptions.CultureInvariant | RegexOptions.Compiled);

        // ------------------------------------------------------------------ import

        /// <summary>Imports the snapshot files of a folder that are newer than the last one imported. The store must be writable and no other writer may run.</summary>
        public static DirectoryImportResult Import(Store store, string folder)
        {
            return Import(store, folder, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        }

        public static DirectoryImportResult Import(Store store, string folder, long nowMs)
        {
            var result = new DirectoryImportResult();
            var messages = new List<string>();
            try
            {
                if (store == null || store.ReadOnly || string.IsNullOrEmpty(folder) || !Directory.Exists(folder)) return result;
                if (!store.HasTable("discover_snapshot") || !store.HasTable("discover_object")) return result;
                long last = Math.Max(ReadLast(store), store.Scalar("SELECT COALESCE(MAX(taken_ms), 0) FROM discover_snapshot;", null));
                var files = new List<KeyValuePair<long, string>>();
                foreach (string path in Directory.EnumerateFiles(folder))
                {
                    Match m = FileNameRx.Match(Path.GetFileName(path));
                    if (!m.Success) continue;
                    long stamp = StampMs(m.Groups[1].Value);
                    // The name carries the time the file was written, never earlier than the time the directory was read: a file named at or before the last snapshot holds nothing new.
                    if (stamp > 0 && stamp <= last) { result.Skipped++; continue; }
                    files.Add(new KeyValuePair<long, string>(stamp, path));
                }
                foreach (var file in files.OrderBy(f => f.Key).ThenBy(f => f.Value, StringComparer.OrdinalIgnoreCase))
                {
                    string name = Path.GetFileName(file.Value);
                    try
                    {
                        long taken = ImportFile(store, file.Value, file.Key, nowMs, ref last, messages);
                        if (taken > 0) result.Imported++; else result.Skipped++;
                    }
                    catch (Exception error)
                    {
                        result.Skipped++;
                        messages.Add("WARN|The Discover snapshot " + name + " could not be imported: " + error.GetType().Name + ": " + Identity.Cap(Clean(error.Message, 300), 300));
                    }
                }
                result.LastSnapshotMs = last;
            }
            catch (Exception error)
            {
                messages.Add("WARN|The Discover snapshots could not be read: " + error.GetType().Name + ": " + Identity.Cap(Clean(error.Message, 300), 300));
            }
            result.Messages = messages.ToArray();
            return result;
        }

        static long StampMs(string stamp)
        {
            DateTime d;
            if (!DateTime.TryParseExact(stamp, "yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out d)) return 0;
            return new DateTimeOffset(d, TimeSpan.Zero).ToUnixTimeMilliseconds();
        }

        static long ReadLast(Store store)
        {
            using (var c = store.Command("SELECT value FROM metadata WHERE key=@k;"))
            {
                c.Parameters.AddWithValue("@k", Store.DiscoverLastKey);
                object v = c.ExecuteScalar();
                long n;
                return v != null && !(v is DBNull) && long.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out n) ? n : 0;
            }
        }

        /// <summary>Imports one file; returns the time of the snapshot, or 0 when the file was left alone (a message says why when it is not simply already known).</summary>
        static long ImportFile(Store store, string path, long fileStampMs, long nowMs, ref long last, List<string> messages)
        {
            string name = Path.GetFileName(path);
            var info = new FileInfo(path);
            if ((info.Attributes & FileAttributes.ReparsePoint) != 0) { messages.Add("WARN|The Discover snapshot " + name + " is a link: it is not read."); return 0; }
            if (info.Length > MaxFileBytes) { messages.Add("WARN|The Discover snapshot " + name + " is larger than 16 MB: it is not read."); return 0; }
            byte[] bytes;
            using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                if (stream.Length > MaxFileBytes) { messages.Add("WARN|The Discover snapshot " + name + " is larger than 16 MB: it is not read."); return 0; }
                bytes = new byte[stream.Length];
                int read = 0;
                while (read < bytes.Length) { int n = stream.Read(bytes, read, bytes.Length - read); if (n <= 0) break; read += n; }
                if (read != bytes.Length) Array.Resize(ref bytes, read);
            }
            int offset = bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF ? 3 : 0;
            JsonDocument document;
            try
            {
                document = JsonDocument.Parse(new ReadOnlyMemory<byte>(bytes, offset, bytes.Length - offset),
                    new JsonDocumentOptions { MaxDepth = 16, AllowTrailingCommas = false, CommentHandling = JsonCommentHandling.Disallow });
            }
            catch (JsonException) { messages.Add("WARN|The Discover snapshot " + name + " is not valid JSON: it is not imported."); return 0; }
            using (document)
            {
                JsonElement root = document.RootElement;
                if (root.ValueKind != JsonValueKind.Object) { messages.Add("WARN|The Discover snapshot " + name + " is not a JSON object: it is not imported."); return 0; }
                JsonElement schema;
                if (TryGet(root, "schema", out schema))
                {
                    int version;
                    if (schema.ValueKind != JsonValueKind.Number || !schema.TryGetInt32(out version) || version != 1)
                    {
                        messages.Add("WARN|The Discover snapshot " + name + " was written in a format this version does not read: it is not imported.");
                        return 0;
                    }
                }
                long taken = 0;
                JsonElement takenText;
                DateTimeOffset parsed;
                if (TryGet(root, "takenUtc", out takenText) && takenText.ValueKind == JsonValueKind.String
                    && DateTimeOffset.TryParse(takenText.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out parsed))
                    taken = parsed.ToUnixTimeMilliseconds();
                if (taken <= 0) taken = fileStampMs;
                if (taken <= 0) { messages.Add("WARN|The Discover snapshot " + name + " does not say when it was taken: it is not imported."); return 0; }
                if (taken > nowMs + DayMs) { messages.Add("WARN|The Discover snapshot " + name + " is dated in the future: it is not imported (check the clock of the computer that ran Discover)."); return 0; }
                if (taken <= last) return 0;

                var kinds = new List<string>();
                var items = new Dictionary<string, List<JsonElement>>(StringComparer.Ordinal);
                int rejected = 0;
                for (int i = 0; i < DirectoryKinds.All.Length; i++)
                {
                    JsonElement array;
                    if (!TryGet(root, DirectoryKinds.Properties[i], out array) || array.ValueKind != JsonValueKind.Array) continue;
                    kinds.Add(DirectoryKinds.All[i]);
                    var list = new List<JsonElement>();
                    foreach (var item in array.EnumerateArray())
                    {
                        if (item.ValueKind != JsonValueKind.Object) { rejected++; continue; }
                        if (list.Count >= MaxObjectsPerKind) { rejected++; continue; }
                        list.Add(item);
                    }
                    items[DirectoryKinds.All[i]] = list;
                }

                string via = TryGet(root, "via", out takenText) && takenText.ValueKind == JsonValueKind.String ? Clean(takenText.GetString(), 160) : "";
                string origin = "kinds:" + string.Join(",", kinds) + ";via:" + via;
                var counts = new Dictionary<string, int>(StringComparer.Ordinal);
                using (var tx = store.Begin())
                {
                    long id;
                    using (var c = store.Command("INSERT INTO discover_snapshot(taken_ms, imported_ms, origin) VALUES(@t, @i, @o) ON CONFLICT(taken_ms) DO NOTHING RETURNING id;", tx))
                    {
                        c.Parameters.AddWithValue("@t", taken);
                        c.Parameters.AddWithValue("@i", nowMs);
                        c.Parameters.AddWithValue("@o", origin);
                        object v = c.ExecuteScalar();
                        if (v == null || v is DBNull) { tx.Rollback(); return 0; }
                        id = Convert.ToInt64(v, CultureInfo.InvariantCulture);
                    }
                    foreach (string kind in kinds)
                    {
                        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                        int stored = 0;
                        foreach (var item in items[kind])
                        {
                            string key = KeyOf(kind, item);
                            if (key == null) { rejected++; continue; }
                            if (!seen.Add(key)) continue;
                            Upsert(store, tx, kind, key, item, id, taken);
                            stored++;
                        }
                        counts[kind] = stored;
                    }
                    using (var c = store.Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
                    {
                        c.Parameters.AddWithValue("@k", Store.DiscoverLastKey);
                        c.Parameters.AddWithValue("@v", taken.ToString(CultureInfo.InvariantCulture));
                        c.ExecuteNonQuery();
                    }
                    tx.Commit();
                }
                last = taken;
                var parts = new List<string>();
                foreach (string kind in DirectoryKinds.All)
                    if (counts.ContainsKey(kind)) parts.Add(counts[kind].ToString(CultureInfo.InvariantCulture) + " " + Label(kind, counts[kind]));
                string notRead = string.Join(", ", DirectoryKinds.All.Where(k => !counts.ContainsKey(k)).Select(k => Label(k, 2)));
                messages.Add("INFO|Discover snapshot of " + DirectoryLookup.DateText(taken) + " imported: " + (parts.Count > 0 ? string.Join(", ", parts) : "no directory object")
                    + (notRead.Length > 0 ? " (not read: " + notRead + ")" : "") + ".");
                if (rejected > 0) messages.Add("WARN|" + rejected.ToString(CultureInfo.InvariantCulture) + " object(s) of the Discover snapshot " + name + " without a valid identifier, or beyond the limit of " + MaxObjectsPerKind.ToString(CultureInfo.InvariantCulture) + " per kind, were not imported.");
                return taken;
            }
        }

        static string Label(string kind, int count)
        {
            if (kind == DirectoryKinds.TransportRule) return count == 1 ? "transport rule" : "transport rules";
            if (kind == DirectoryKinds.SendConnector) return count == 1 ? "Send connector" : "Send connectors";
            return count == 1 ? "Edge server" : "Edge servers";
        }

        static bool TryGet(JsonElement o, string name, out JsonElement value)
        {
            foreach (var p in o.EnumerateObject())
                if (string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase)) { value = p.Value; return true; }
            value = default(JsonElement);
            return false;
        }

        static string StringOf(JsonElement o, string name, int max)
        {
            JsonElement v;
            if (!TryGet(o, name, out v) || v.ValueKind != JsonValueKind.String) return "";
            return Clean(v.GetString(), max);
        }

        /// <summary>The key of an object: its GUID for a rule and a Send connector (a value that is not a GUID is refused), its upper-case name for an Edge Transport server.</summary>
        static string KeyOf(string kind, JsonElement item)
        {
            if (kind == DirectoryKinds.EdgeServer)
            {
                string name = StringOf(item, "name", MaxNameChars).ToUpperInvariant();
                return name.Length > 0 ? name : null;
            }
            JsonElement g;
            if (!TryGet(item, "guid", out g) || g.ValueKind != JsonValueKind.String) return null;
            Guid guid;
            return Guid.TryParse((g.GetString() ?? "").Trim(), out guid) ? guid.ToString("D", CultureInfo.InvariantCulture) : null;
        }

        /// <summary>Text from a file: control characters removed, at most max characters. It stays text: nothing here is ever rendered as markup.</summary>
        internal static string Clean(string text, int max)
        {
            if (string.IsNullOrEmpty(text)) return "";
            var sb = new StringBuilder(Math.Min(text.Length, max));
            foreach (char ch in text)
            {
                if (sb.Length >= max) break;
                if (char.IsControl(ch)) continue;
                sb.Append(ch);
            }
            string s = sb.ToString().Trim();
            if (s.Length > 0 && char.IsHighSurrogate(s[s.Length - 1])) s = s.Substring(0, s.Length - 1);
            return s;
        }

        static void Upsert(Store store, SqliteTransaction tx, string kind, string key, JsonElement item, long snapshotId, long takenMs)
        {
            string name = StringOf(item, "name", MaxNameChars);
            string oldName = null, oldData = null;
            bool exists = false;
            using (var c = store.Command("SELECT name, data FROM discover_object WHERE kind=@k AND guid=@g;", tx))
            {
                c.Parameters.AddWithValue("@k", kind);
                c.Parameters.AddWithValue("@g", key);
                using (var r = c.ExecuteReader())
                    if (r.Read()) { exists = true; oldName = r.IsDBNull(0) ? null : r.GetString(0); oldData = r.IsDBNull(1) ? null : r.GetString(1); }
            }
            // The names the object had before: a rename keeps the row and the old names stay findable.
            var previous = DirectoryLookup.PreviousNamesOf(oldData);
            if (exists && !string.IsNullOrEmpty(oldName) && !string.Equals(oldName, name, StringComparison.OrdinalIgnoreCase)
                && !previous.Any(p => string.Equals(p.Key, oldName, StringComparison.OrdinalIgnoreCase)))
                previous.Insert(0, new KeyValuePair<string, long>(oldName, takenMs));
            previous = previous.Where(p => !string.Equals(p.Key, name, StringComparison.OrdinalIgnoreCase)).Take(MaxPreviousNames).ToList();
            string data = BuildData(kind, item, previous);
            string sql = exists
                ? "UPDATE discover_object SET name=@n, data=@d, last_snapshot=@s WHERE kind=@k AND guid=@g;"
                : "INSERT INTO discover_object(kind, guid, name, data, first_snapshot, last_snapshot) VALUES(@k, @g, @n, @d, @s, @s);";
            using (var c = store.Command(sql, tx))
            {
                c.Parameters.AddWithValue("@k", kind);
                c.Parameters.AddWithValue("@g", key);
                c.Parameters.AddWithValue("@n", name);
                c.Parameters.AddWithValue("@d", data);
                c.Parameters.AddWithValue("@s", snapshotId);
                c.ExecuteNonQuery();
            }
        }

        static string BuildData(string kind, JsonElement item, List<KeyValuePair<string, long>> previous)
        {
            using (var stream = new MemoryStream())
            {
                using (var w = new Utf8JsonWriter(stream))
                {
                    w.WriteStartObject();
                    if (kind == DirectoryKinds.TransportRule)
                    {
                        w.WriteString("state", StringOf(item, "state", 64));
                        w.WriteString("mode", StringOf(item, "mode", 64));
                        JsonElement p;
                        int priority;
                        if (TryGet(item, "priority", out p) && p.ValueKind == JsonValueKind.Number && p.TryGetInt32(out priority)) w.WriteNumber("priority", priority); else w.WriteNull("priority");
                    }
                    else if (kind == DirectoryKinds.SendConnector)
                    {
                        JsonElement e;
                        w.WriteBoolean("enabled", !TryGet(item, "enabled", out e) || e.ValueKind != JsonValueKind.False);
                        w.WriteBoolean("dnsRouting", TryGet(item, "dnsRouting", out e) && e.ValueKind == JsonValueKind.True);
                        WriteList(w, "smartHosts", item);
                        WriteList(w, "addressSpaces", item);
                        WriteList(w, "sourceServers", item);
                    }
                    else
                    {
                        w.WriteString("fqdn", StringOf(item, "fqdn", MaxNameChars));
                        WriteList(w, "addresses", item);
                        w.WriteString("site", StringOf(item, "site", MaxNameChars));
                    }
                    w.WriteStartArray("previousNames");
                    foreach (var p in previous)
                    {
                        w.WriteStartObject();
                        w.WriteString("name", p.Key);
                        w.WriteNumber("untilMs", p.Value);
                        w.WriteEndObject();
                    }
                    w.WriteEndArray();
                    w.WriteEndObject();
                }
                return Encoding.UTF8.GetString(stream.ToArray());
            }
        }

        static void WriteList(Utf8JsonWriter w, string name, JsonElement item)
        {
            w.WriteStartArray(name);
            JsonElement array;
            if (TryGet(item, name, out array) && array.ValueKind == JsonValueKind.Array)
            {
                int n = 0;
                foreach (var e in array.EnumerateArray())
                {
                    if (e.ValueKind != JsonValueKind.String) continue;
                    if (n++ >= MaxListItems) break;
                    w.WriteStringValue(Clean(e.GetString(), MaxListItemChars));
                }
            }
            w.WriteEndArray();
        }

        /// <summary>The kinds a snapshot read, as its origin records them (null when the origin does not say).</summary>
        internal static string[] KindsOfOrigin(string origin)
        {
            if (origin == null || !origin.StartsWith("kinds:", StringComparison.Ordinal)) return null;
            int end = origin.IndexOf(';');
            string list = end < 0 ? origin.Substring(6) : origin.Substring(6, end - 6);
            return list.Length == 0 ? new string[0] : list.Split(',');
        }

        // ------------------------------------------------------------------ state

        /// <summary>The Discover state of a database with the limit of 30 days and the logs of the last 7 days.</summary>
        public static DirectoryStatus Status(Store store, int maxAgeDays)
        {
            return Status(store, maxAgeDays, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), 7);
        }

        /// <summary>
        /// The Discover state of a database: how old the latest snapshot is against maxAgeDays, and the Send connectors and transport rule
        /// identifiers of the last windowDays days of logs that no snapshot knows. A database without snapshot gives HasSnapshot false (its reports
        /// behave as before). Read-only: nothing is written.
        /// </summary>
        public static DirectoryStatus Status(Store store, int maxAgeDays, long nowMs, int windowDays)
        {
            maxAgeDays = Math.Max(1, Math.Min(3650, maxAgeDays));
            windowDays = Math.Max(1, Math.Min(90, windowDays));
            var status = new DirectoryStatus();
            var warnings = new List<string>();
            DirectoryLookup lookup = DirectoryLookup.Read(store);
            if (lookup.LastSnapshotMs <= 0)
            {
                warnings.Add("Discover has not recorded the connectors, transport rules and Edge servers yet. Rejections show the identifier of the rule, and \"Sent to Edge\" is never shown. Run " + DiscoverCommand + " once with this version.");
                status.Warnings = warnings.ToArray();
                return status;
            }
            status.HasSnapshot = true;
            status.LastSnapshotMs = lookup.LastSnapshotMs;
            long age = Math.Max(0, nowMs - lookup.LastSnapshotMs);
            status.AgeDays = (int)Math.Min(int.MaxValue, age / DayMs);
            status.Stale = age > maxAgeDays * DayMs;
            if (status.Stale)
                warnings.Add("The last Discover is " + status.AgeDays.ToString(CultureInfo.InvariantCulture) + " days old (" + DirectoryLookup.DateText(lookup.LastSnapshotMs)
                    + "). Names of connectors and transport rules may have changed since. Run " + DiscoverCommand + " again.");
            try { NoteSeenFromStore(store, lookup, nowMs - windowDays * DayMs); }
            catch (Exception) { /* the logs cannot be read here: the drift check says nothing */ }
            var unknown = lookup.UnknownSeen;
            status.Unknown = unknown.ToArray();
            if (status.Unknown.Length > 0)
            {
                const int shown = 8;
                string list = string.Join(", ", status.Unknown.Take(shown)) + (status.Unknown.Length > shown ? ", and " + (status.Unknown.Length - shown).ToString(CultureInfo.InvariantCulture) + " more" : "");
                warnings.Add("The logs name " + status.Unknown.Length.ToString(CultureInfo.InvariantCulture) + " connectors or transport rules that the last Discover does not know: " + list + ". Run " + DiscoverCommand + " again.");
            }
            if (lookup.KindsRead != null)
            {
                var missing = new List<string>();
                for (int i = 0; i < DirectoryKinds.All.Length; i++)
                    if (!lookup.KindsRead.Contains(DirectoryKinds.All[i], StringComparer.Ordinal)) missing.Add(i == 0 ? "transport rules" : i == 1 ? "Send connectors" : "Edge servers");
                status.NotRead = missing.ToArray();
                if (missing.Count > 0)
                    warnings.Add("Discover could not read the " + string.Join(", ", missing) + ": your account may not run that command. The reports work without them.");
            }
            status.Warnings = warnings.ToArray();
            return status;
        }

        /// <summary>
        /// Notes in the lookup the Send connectors and the transport rule identifiers the stored logs show since sinceMs. The Send connectors come from
        /// the hourly SMTP counters and from the newest SEND events; the rule identifiers from the custom data of the newest agent events (the value
        /// after "ruleId=", or any GUID when the text has none). Each query reads at most MaxSeenRows rows.
        /// </summary>
        internal static void NoteSeenFromStore(Store store, DirectoryLookup lookup, long sinceMs)
        {
            if (store.HasTable("smtp_connection_hour"))
                using (var c = store.Command("SELECT DISTINCT connector FROM smtp_connection_hour WHERE hour_ms >= @s AND direction = 'Send' AND connector <> '';"))
                {
                    c.Parameters.AddWithValue("@s", sinceMs - (sinceMs % 3600000L) - 3600000L);
                    using (var r = c.ExecuteReader()) while (r.Read()) lookup.NoteSeen("connector", r.GetString(0));
                }
            if (!store.HasTable("message_event")) return;
            using (var c = store.Command("SELECT connector FROM (SELECT connector FROM message_event WHERE time_ms >= @s AND event_id = 'SEND' ORDER BY time_ms DESC LIMIT " + MaxSeenRows.ToString(CultureInfo.InvariantCulture)
                + ") WHERE connector IS NOT NULL AND connector <> '' GROUP BY connector;"))
            {
                c.Parameters.AddWithValue("@s", sinceMs);
                using (var r = c.ExecuteReader()) while (r.Read()) lookup.NoteSeen("connector", r.GetString(0));
            }
            if (!HasColumn(store, "message_event", "custom_data")) return;
            using (var c = store.Command("SELECT DISTINCT custom_data FROM (SELECT custom_data FROM message_event WHERE time_ms >= @s AND event_id = 'AGENTINFO' AND custom_data IS NOT NULL ORDER BY time_ms DESC LIMIT "
                + MaxSeenRows.ToString(CultureInfo.InvariantCulture) + ");"))
            {
                c.Parameters.AddWithValue("@s", sinceMs);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        string text = r.GetString(0);
                        // The stored custom data names each rule of the event: 'ruleId=<id>;action=<a>;mode=<m>', the rules separated by '|'.
                        bool named = false;
                        foreach (Match m in RuleIdRx.Matches(text)) { lookup.NoteSeen("rule", m.Groups[1].Value); named = true; }
                        if (named) continue;
                        Match any = AnyGuidRx.Match(text);
                        if (any.Success) lookup.NoteSeen("rule", any.Value);
                    }
            }
        }

        static bool HasColumn(Store store, string table, string column)
        {
            using (var c = store.Command("SELECT 1 FROM pragma_table_info(@t) WHERE name = @c;"))
            {
                c.Parameters.AddWithValue("@t", table);
                c.Parameters.AddWithValue("@c", column);
                return c.ExecuteScalar() != null;
            }
        }
    }
}
