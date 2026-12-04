// =============================================================================
//  Exchange Log Report - engine, report and portal: summary and coverage
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  What the report says and what its data covers. The summary is one sentence per view (what was read, Mail flow, Client access, Usage, Health, and
//  Servers to decommission when servers are listed), written in words from the answers of the views: what needs attention, each fact a link to the place
//  that proves it, and no figure (each figure has one home, on a tile or in a list). The report carries it as ext.views.summary
//  (ReportBuilder.ContributeSummary, declared in Engine.Report.cs, implemented here); the portal answers it at GET /api/summary for the selection (route
//  registered in Engine.Serve.cs), from the same answers of the views, and the page asks for it when its panel is opened. The wording is the "summary"
//  part of Report.help.json; this file holds the rules (which clause, which link), never a text of its own.
//
//  What the data covers is the coverage of OnboardingData (Engine.ReportOnboarding.cs): the report carries it in ext.onboarding, the portal answers it at
//  GET /api/coverage with the same figures for the selection.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The sentences of the summary, built from the answers of the views.</summary>
    internal static class SummaryFigures
    {
        /// <summary>The texts of the summary that the anonymised export keeps as they are (see Anonymiser.BuildExtFields): the words, the places of the links and the filters they set.</summary>
        internal static readonly string[] ExtVocabulary =
        {
            "views/summary/items[]/id", "views/summary/items[]/links[]/nav/view", "views/summary/items[]/links[]/nav/sub", "views/summary/items[]/links[]/nav/focus/part",
            "views/summary/items[]/links[]/nav/sort[]", "views/summary/items[]/links[]/nav/filters/m.Result[]", "views/summary/items[]/links[]/nav/filters/m.Outcome",
            "views/summary/items[]/links[]/nav/filters/m.Outcome[]", "views/summary/items[]/links[]/nav/filters/x.Outcome", "views/summary/items[]/links[]/nav/filters/m.Resolution",
            "views/summary/items[]/links[]/nav/filters/f.TLS", "views/summary/items[]/links[]/nav/filters/m.Protocols[]"
        };
        internal static readonly string[] ExtSentences = { "views/summary/items[]/text", "views/summary/items[]/links[]/text", "views/summary/caution" };
        internal static readonly string[] ExtHosts = { "views/summary/items[]/links[]/nav/focus/server" };

        /// <summary>The names listed in a sentence before the rest is said with a word.</summary>
        const int NamesMax = 6;
        /// <summary>The verdict of a server that no account and no mail used.</summary>
        const string NoRealUsage = "No real usage";

        // ------------------------------------------------------------------ reading the answers

        static JsonNode Get(JsonNode node, params string[] path)
        {
            foreach (string key in path)
            {
                var o = node as JsonObject;
                if (o == null || !o.TryGetPropertyValue(key, out node)) return null;
            }
            return node;
        }

        static long Num(JsonNode node)
        {
            var v = node as JsonValue;
            long l; double d;
            if (v == null) return 0;
            if (v.TryGetValue(out l)) return l;
            return v.TryGetValue(out d) ? (long)d : 0;
        }

        static bool Flag(JsonNode node) { var v = node as JsonValue; bool b; return v != null && v.TryGetValue(out b) && b; }

        static string Str(JsonNode node) { var v = node as JsonValue; string s; return v != null && v.TryGetValue(out s) ? s : null; }

        /// <summary>The answer exists and does not say it is not available.</summary>
        static bool Available(JsonNode node)
        {
            var o = node as JsonObject;
            if (o == null) return false;
            JsonNode a;
            return !(o.TryGetPropertyValue("available", out a) && a is JsonValue && !Flag(a));
        }

        static IEnumerable<string> Strings(JsonNode node)
        {
            var a = node as JsonArray;
            if (a == null) yield break;
            foreach (var item in a) { string s = Str(item); if (!string.IsNullOrWhiteSpace(s)) yield return s; }
        }

        static IEnumerable<JsonObject> Objects(JsonNode node)
        {
            var a = node as JsonArray;
            if (a == null) yield break;
            foreach (var item in a) { var o = item as JsonObject; if (o != null) yield return o; }
        }

        /// <summary>A figure of a tile: zero when the tile says it is not available.</summary>
        static long Count(JsonNode tile) { return Available(tile) ? Num(Get(tile, "count")) : 0; }

        /// <summary>The two parts of the Mail flow answer as the whole answer; null when they are not the two halves of one answer.</summary>
        internal static JsonNode JoinMailParts(JsonObject quick, JsonObject pressure)
        {
            if (quick == null || pressure == null || !Flag(Get(quick, "available")) || !Flag(Get(pressure, "available"))) return null;
            var quickServers = Get(quick, "servers") as JsonArray;
            var pressureServers = Get(pressure, "servers") as JsonArray;
            var quickTiles = Get(quick, "tiles") as JsonObject;
            var pressureTiles = Get(pressure, "tiles") as JsonObject;
            if (quickServers == null || pressureServers == null || quickTiles == null || pressureTiles == null || quickServers.Count != pressureServers.Count) return null;
            var servers = new JsonArray();
            for (int i = 0; i < quickServers.Count; i++)
            {
                var a = quickServers[i] as JsonObject;
                var b = pressureServers[i] as JsonObject;
                if (a == null || b == null || !string.Equals(Str(Get(a, "server")), Str(Get(b, "server")), StringComparison.OrdinalIgnoreCase)) return null;
                var entry = (JsonObject)a.DeepClone();
                foreach (var pair in b)
                    if (pair.Key != "server" && pair.Key != "functions") entry[pair.Key] = pair.Value == null ? null : pair.Value.DeepClone();
                servers.Add(entry);
            }
            var tiles = (JsonObject)quickTiles.DeepClone();
            foreach (var pair in pressureTiles) tiles[pair.Key] = pair.Value == null ? null : pair.Value.DeepClone();
            var joined = new JsonObject { ["available"] = true };
            var lateMs = Get(quick, "lateMs");
            if (lateMs != null) joined["lateMs"] = lateMs.DeepClone();
            joined["tiles"] = tiles;
            joined["servers"] = servers;
            return joined;
        }

        // ------------------------------------------------------------------ the wording

        /// <summary>The "summary" part of Report.help.json, next to the template of the report (or in the folder of the templates of the portal); null when there is none.</summary>
        internal static JsonElement? Words(string templatePath)
        {
            if (string.IsNullOrEmpty(templatePath)) return null;
            using (var doc = JsonDocument.Parse(ReportBuilder.TemplateData(templatePath, ReportBuilder.HelpFileName)))
            {
                JsonElement summary;
                if (!doc.RootElement.TryGetProperty("summary", out summary) || summary.ValueKind != JsonValueKind.Object) return null;
                return summary.Clone();
            }
        }

        static string Word(JsonElement parent, params string[] path)
        {
            JsonElement e = parent;
            foreach (string name in path)
                if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out e)) throw new KeyNotFoundException("Report.help.json: summary text '" + string.Join(".", path) + "' is missing.");
            if (e.ValueKind != JsonValueKind.String) throw new KeyNotFoundException("Report.help.json: summary text '" + string.Join(".", path) + "' is not a text.");
            return e.GetString();
        }

        static string Fill(string template, params string[] pairs)
        {
            string text = template;
            for (int i = 0; i + 1 < pairs.Length; i += 2) text = text.Replace("{" + pairs[i] + "}", pairs[i + 1] ?? "");
            return text;
        }

        /// <summary>A part of a sentence: its text, and the words of it that are a link and where the link leads (none: plain words).</summary>
        sealed class Clause
        {
            internal string Text, Link;
            internal Dictionary<string, object> Nav;
        }

        /// <summary>A clause from its wording: the words between [[ and ]] are the link.</summary>
        static Clause Say(string wording, Dictionary<string, object> nav, params string[] pairs)
        {
            string text = Fill(wording, pairs), link = null;
            int a = text.IndexOf("[[", StringComparison.Ordinal), b = text.IndexOf("]]", StringComparison.Ordinal);
            if (a >= 0 && b > a) { link = text.Substring(a + 2, b - a - 2); text = text.Remove(b, 2).Remove(a, 2); }
            return new Clause { Text = text, Link = link, Nav = link != null ? nav : null };
        }

        static Dictionary<string, object> Item(string id, string template, IEnumerable<Clause> clauses, string separator, params string[] pairs)
        {
            var list = clauses.Where(c => c != null).ToList();
            var all = new List<string>(pairs) { "parts", string.Join(separator, list.Select(c => c.Text)) };
            string text = Fill(template.Replace("**", ""), all.ToArray());
            var links = new List<object>();
            foreach (var c in list)
                if (c.Link != null && c.Nav != null && text.IndexOf(c.Link, StringComparison.Ordinal) >= 0)
                    links.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "text", c.Link }, { "nav", c.Nav } });
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "id", id }, { "text", text }, { "links", links.ToArray() } };
        }

        static Dictionary<string, object> Plain(string id, string template, params string[] pairs) { return Item(id, template, new Clause[0], "; ", pairs); }

        static string Names(IEnumerable<string> names, string others)
        {
            var list = names.Where(n => !string.IsNullOrWhiteSpace(n)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            return list.Count > NamesMax ? string.Join(", ", list.Take(NamesMax)) + " " + others : string.Join(", ", list);
        }

        // ------------------------------------------------------------------ the places of the links

        static Dictionary<string, object> Nav(string view, string sub = null, Dictionary<string, object> focus = null, Dictionary<string, object> filters = null, object[] sort = null)
        {
            var d = new Dictionary<string, object>(StringComparer.Ordinal) { { "view", view } };
            if (sub != null) d["sub"] = sub;
            if (focus != null && focus.Count > 0) d["focus"] = focus;
            if (filters != null && filters.Count > 0) d["filters"] = filters;
            if (sort != null) d["sort"] = sort;
            return d;
        }

        static Dictionary<string, object> Focus(string part, string server = null, object hour = null)
        {
            var d = new Dictionary<string, object>(StringComparer.Ordinal);
            if (!string.IsNullOrEmpty(part)) d["part"] = part;
            if (!string.IsNullOrEmpty(server)) d["server"] = server;
            if (hour != null) d["hour"] = hour;
            return d;
        }

        static string Key(string server) { return (server ?? "").ToLowerInvariant(); }

        // ------------------------------------------------------------------ the sentences

        /// <summary>
        /// The summary of a selection. The input holds, as the views answer them: edge (an Edge Transport report), servers, tables (the lists the page has), mail, client,
        /// usage, decommission, health, verdicts (server, verdict of each server), coverage (CoverageDigest), withoutTls (SMTP clients that sent mail without TLS, or null).
        /// </summary>
        internal static Dictionary<string, object> Build(JsonObject input, JsonElement words)
        {
            bool edge = Flag(Get(input, "edge"));
            var tables = new HashSet<string>(Strings(Get(input, "tables")), StringComparer.OrdinalIgnoreCase);
            var servers = Strings(Get(input, "servers")).ToList();
            var coverage = Get(input, "coverage");
            string others = Word(words, "others");
            var covers = Nav("health", "coverage");
            var items = new List<object>();

            items.Add(Read(words, servers, coverage, edge, covers, others));
            items.Add(MailFlow(words, input, tables, coverage, edge));
            // An Edge report has no client access and no usage.
            if (!edge) { items.Add(ClientAccess(words, input, tables)); items.Add(Usage(words, input, tables, others)); }
            items.Add(Health(words, input, covers, others));
            var decommission = Decommission(words, input, others);
            if (decommission != null) items.Add(decommission);

            string caution = null;
            if (!edge)
            {
                var unused = Objects(Get(input, "verdicts")).Where(v => Str(Get(v, "verdict")) == NoRealUsage).Select(v => Str(Get(v, "server"))).ToList();
                if (unused.Count > 0) caution = Fill(Word(words, "caution").Replace("**", ""), "server", string.Join(", ", unused));
            }
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", true }, { "items", items.ToArray() }, { "caution", caution } };
        }

        static string Stamp(JsonNode seconds) { return DateTimeOffset.FromUnixTimeSeconds(Num(seconds)).ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture); }

        static object Read(JsonElement words, List<string> servers, JsonNode coverage, bool edge, Dictionary<string, object> covers, string others)
        {
            string names = Names(servers, others);
            if (!Available(coverage)) return Plain("read", Word(words, "read", "unknown"), "names", names);
            var first = Get(coverage, "firstLine", "time"); var last = Get(coverage, "lastLine", "time");
            string template = first != null && last != null ? Word(words, "read", "template") : Word(words, "read", "none");
            var gap = Say(Word(words, "read", Num(Get(coverage, "daysWithoutData")) > 0 ? "gaps" : "complete"), edge ? null : covers);
            // An Edge Transport server has no client access: that fact belongs to what was read.
            var clauses = edge ? new[] { Say(Word(words, "read", "edge"), null), gap } : new[] { gap };
            return Item("read", template, clauses, " ", "names", names, "first", first != null ? Stamp(first) : "", "last", last != null ? Stamp(last) : "");
        }

        static object MailFlow(JsonElement words, JsonObject input, HashSet<string> tables, JsonNode coverage, bool edge)
        {
            var W = new Func<string, string>(k => Word(words, "mail", k));
            if (Available(coverage) && Num(Get(coverage, "mailLines")) == 0) return Plain("mail", W("noLog"));
            var mail = Get(input, "mail");
            if (!Available(mail)) return Plain("mail", W(Str(Get(mail, "reason")) == "UserFilter" ? "userFilter" : "unavailable"));
            var parts = new List<Clause>();
            var t = Get(mail, "tiles");
            if (Count(Get(t, "late")) > 0) parts.Add(Say(W("late"), Nav("mail", "mailstats", Focus("ms-delivery"))));
            if (Count(Get(t, "unresolved")) > 0)
                parts.Add(Say(W("refused"), tables.Contains("messages")
                    ? Nav("mail", "messages", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "m.Result", new[] { "Refused (SMTP)", "Not delivered", "Pending" } } })
                    : Nav("mail", "smtpclients", sort: new object[] { "Rejected", -1 })));
            var deferred = Get(t, "deferred");
            if (Count(deferred) > 0)
            {
                string server = Str(Get(deferred, "server"));
                parts.Add(Say(W(server != null ? "deferredOn" : "deferred"), Nav("mail", "queues", Focus(server != null ? "qp-" + Key(server) : null, server)), "server", server));
            }
            var pressure = Get(t, "backPressure");
            if (Available(pressure) && Num(Get(pressure, "episodes")) > 0)
            {
                string server = Str(Get(pressure, "server"));
                bool many = Num(Get(pressure, "servers")) > 1 || server == null;
                parts.Add(Say(W(many ? "backPressureMany" : "backPressure"), Nav("mail", "queues", many ? null : Focus("qs-" + Key(server), server, Num(Get(pressure, "from")))), "server", server));
            }
            var poison = Objects(Get(mail, "servers")).Where(s => Num(Get(s, "poison")) > 0).Select(s => Str(Get(s, "server"))).Where(n => n != null).ToList();
            if (poison.Count > 0)
                parts.Add(Say(W("poison"), Nav("mail", "queues", poison.Count == 1 ? Focus("qs-" + Key(poison[0]), poison[0]) : null), "servers", string.Join(", ", poison)));
            if (Flag(Get(input, "withoutTls")))
                parts.Add(Say(W("noTls"), tables.Contains("smtpclients")
                    ? Nav("mail", "smtpclients", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "f.TLS", "=No" } })
                    : Nav("mail")));
            return parts.Count == 0 ? Plain("mail", W(edge ? "noneEdge" : "none")) : Item("mail", W("template"), parts, "; ");
        }

        static object ClientAccess(JsonElement words, JsonObject input, HashSet<string> tables)
        {
            var W = new Func<string, string>(k => Word(words, "client", k));
            var client = Get(input, "client");
            if (!Available(client)) return Plain("client", W("unavailable"));
            var t = Get(client, "tiles");
            var parts = new List<Clause>();
            bool sessions = tables.Contains("sessions");
            if (sessions)
            {
                if (Num(Get(t, "sessionsWithFailures")) > 0)
                    parts.Add(Say(W("failedSessions"), Nav("client", "sessions", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "m.Outcome", new[] { "OK", "OK (slow)" } }, { "x.Outcome", "1" } })));
            }
            else if (Num(Get(t, "failedRequests")) > 0)
                parts.Add(Say(W("failedRequests"), tables.Contains("operations") ? Nav("client", "operations", sort: new object[] { "Failure rate (%)", -1 }) : Nav("client")));
            if (Num(Get(t, "unresolved")) > 0)
                parts.Add(Say(W("unresolved"), tables.Contains("issues")
                    ? Nav("client", "issues", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "m.Resolution", "Unresolved" } }) : Nav("client")));
            if (sessions)
            {
                if (Num(Get(t, "slowSessions")) > 0)
                    parts.Add(Say(W("slowSessions"), Nav("client", "sessions", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "m.Outcome", "OK (slow)" } }, sort: new object[] { "Average (ms)", -1 })));
            }
            else if (Num(Get(t, "slowRequests")) > 0)
                parts.Add(Say(W("slowRequests"), tables.Contains("operations") ? Nav("client", "operations", sort: new object[] { "Slow", -1 }) : Nav("client")));
            return parts.Count == 0 ? Plain("client", W("none")) : Item("client", W("template"), parts, "; ");
        }

        static object Usage(JsonElement words, JsonObject input, HashSet<string> tables, string others)
        {
            var W = new Func<string, string>(k => Word(words, "usage", k));
            var usage = Get(input, "usage");
            bool known = Available(usage);
            if (known && Num(Get(usage, "users")) == 0) return Plain("usage", W("noAccount"));
            var parts = new List<Clause>();
            var unused = Objects(Get(input, "verdicts")).Where(v => Str(Get(v, "verdict")) == NoRealUsage).Select(v => Str(Get(v, "server"))).Where(n => n != null).ToList();
            if (unused.Count > 0) parts.Add(Say(W(unused.Count == 1 ? "unused" : "unusedMany"), Nav("usage", null, Focus(null, unused[0])), "names", Names(unused, others)));
            if (known)
            {
                var a = Get(usage, "authentication");
                if (Num(Get(a, "basic")) > 0) parts.Add(Say(W("basic"), Nav("usage", "adoption")));
                else if (Num(Get(a, "legacy")) > 0) parts.Add(Say(W("legacy"), Nav("usage", "adoption")));
                var old = Get(usage, "old");
                if (Num(Get(old, "users")) > 0)
                {
                    var protocols = ((Get(old, "protocols") as JsonObject) ?? new JsonObject()).Where(p => Num(p.Value) > 0).Select(p => p.Key).ToArray();
                    parts.Add(Say(W("old"), tables.Contains("users") && protocols.Length > 0
                        ? Nav("client", "users", filters: new Dictionary<string, object>(StringComparer.Ordinal) { { "m.Protocols", protocols } }) : Nav("client")));
                }
            }
            return parts.Count == 0 ? Plain("usage", W("none")) : Item("usage", W("template"), parts, "; ");
        }

        static object Health(JsonElement words, JsonObject input, Dictionary<string, object> covers, string others)
        {
            var health = Get(input, "health");
            if (!Available(health) || !Flag(Get(health, "collected"))) return Item("health", Word(words, "health", "none"), new[] { Say(Word(words, "health", "link"), covers) }, "; ");
            var over = Objects(Get(health, "servers")).Where(s => Num(Get(s, "hoursOver")) > 0).OrderByDescending(s => Num(Get(s, "hoursOver"))).ToList();
            if (over.Count == 0) return Plain("health", Word(words, "health", "within"));
            var worst = over[0];
            string names = Names(over.Select(s => Str(Get(s, "server"))), others);
            return Item("health", Word(words, "health", "template"), new[] { Say(Word(words, "health", "over"), Nav("health", "hours", Focus(null, Str(Get(worst, "server")), Num(Get(worst, "worst", "hour")))), "names", names) }, "; ");
        }

        static object Decommission(JsonElement words, JsonObject input, string others)
        {
            var d = Get(input, "decommission");
            if (!Available(d)) return null;
            var listed = Objects(Get(d, "servers")).ToList();
            if (listed.Count == 0) return null;
            var W = new Func<string, string>(k => Word(words, "decommission", k));
            var go = Nav("decommission");
            var parts = new List<Clause>();
            foreach (var pair in new[] { Tuple.Create("ready", "ready"), Tuple.Create("notReady", "used"), Tuple.Create("notProven", "notProven") })
            {
                var names = listed.Where(s => Str(Get(s, "state")) == pair.Item1).Select(s => Str(Get(s, "server"))).Where(n => n != null).ToList();
                if (names.Count > 0) parts.Add(Say(W(pair.Item2), go, "names", Names(names, others)));
            }
            return parts.Count == 0 ? null : Item("decommission", W("template"), parts, "; ");
        }

        // ------------------------------------------------------------------ the inputs

        /// <summary>The part of a coverage (OnboardingData.CoverageOf) that the summary reads: whether the logs have a gap, the first and last line, and whether any mail log was read.</summary>
        internal static JsonObject CoverageDigest(Dictionary<string, object> coverage)
        {
            if (coverage == null) return null;
            var node = JsonSerializer.SerializeToNode(coverage) as JsonObject;
            if (node == null || !Available(node)) return null;
            long mail = 0;
            foreach (var c in Objects(Get(node, "coverage"))) if (Str(Get(c, "family")) == OnboardingData.Mail) mail += Num(Get(c, "lines"));
            var digest = new JsonObject { ["available"] = true, ["daysWithoutData"] = Num(Get(node, "daysWithoutData")), ["mailLines"] = mail };
            foreach (string key in new[] { "firstLine", "lastLine" })
            {
                var time = Get(node, key, "time");
                if (time != null) digest[key] = new JsonObject { ["time"] = Num(time) };
            }
            return digest;
        }

        /// <summary>The server and the verdict of each row of the servers dataset.</summary>
        internal static JsonArray Verdicts(IEnumerable<object[]> serverRows)
        {
            var list = new JsonArray();
            foreach (var r in serverRows ?? new List<object[]>())
                if (r != null && r.Length > 1 && r[0] != null) list.Add(new JsonObject { ["server"] = Convert.ToString(r[0], CultureInfo.InvariantCulture), ["verdict"] = Convert.ToString(r[1], CultureInfo.InvariantCulture) });
            return list;
        }

        /// <summary>
        /// Whether a client of the selection sent mail to a collected server without TLS (a receiving client with a transaction whose TLS version is empty, as the
        /// mail statistics count it); null when the database has not the tables of the SMTP clients.
        /// </summary>
        internal static bool? ClientsWithoutTls(Func<string, SqliteCommand> command, long from, long to, string[] servers)
        {
            using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('smtp_client','smtp_client_hour','smtp_client_value');"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 3) return null;
            var names = (servers ?? new string[0]).Where(s => !string.IsNullOrWhiteSpace(s)).ToArray();
            string where = names.Length == 0 ? "" : " AND c.server COLLATE NOCASE IN (" + string.Join(",", names.Select((s, i) => "@s" + i.ToString(CultureInfo.InvariantCulture))) + ")";
            using (var c = command("SELECT EXISTS(SELECT 1 FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value t ON t.id=h.tls " +
                "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Receive' AND COALESCE(t.text,'')=''" + where + ");"))
            {
                c.Parameters.AddWithValue("@a", Store.FloorHour(from)); c.Parameters.AddWithValue("@b", Store.CeilHour(to));
                for (int i = 0; i < names.Length; i++) c.Parameters.AddWithValue("@s" + i.ToString(CultureInfo.InvariantCulture), names[i]);
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0;
            }
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>
        /// The summary of the report (ext.views.summary), from the answers of the views that the description already holds. Not written when the report has no
        /// page or the summary is off (Report.Summary). A summary that cannot be built is not available in the description and gives one warning; it never fails the report.
        /// </summary>
        static partial void ContributeSummary(ReportContext x)
        {
            var q = x.Request;
            if (!q.WriteHtml || !OnboardingData.Option(q, "Summary", true)) return;
            try
            {
                var words = SummaryFigures.Words(q.TemplatePath);
                if (words == null) return;
                object views, coverage, decommission;
                x.Ext.TryGetValue("views", out views);
                x.Ext.TryGetValue("onboarding", out coverage);
                x.Ext.TryGetValue("decommission", out decommission);
                var answers = views as Dictionary<string, object> ?? new Dictionary<string, object>(StringComparer.Ordinal);
                Func<string, JsonNode> view = name => { object a; return answers.TryGetValue(name, out a) && a != null ? JsonSerializer.SerializeToNode(a) : null; };
                var rows = x.Result.ServerRows ?? new List<object[]>();
                // An Edge Transport server of a report of both roles has no usage to judge: it is no server without real usage.
                var edgeNames = new HashSet<string>(q.EdgeServers ?? new string[0], StringComparer.OrdinalIgnoreCase);
                var judged = q.Edge ? rows : rows.Where(r => r.Length == 0 || r[0] == null || !edgeNames.Contains(Convert.ToString(r[0], CultureInfo.InvariantCulture))).ToList();
                var input = new JsonObject
                {
                    ["edge"] = q.Edge,
                    ["servers"] = new JsonArray(rows.Where(r => r.Length > 0 && r[0] != null).Select(r => (JsonNode)Convert.ToString(r[0], CultureInfo.InvariantCulture)).ToArray()),
                    ["tables"] = new JsonArray(x.Sets.Where(d => d != null).Select(d => (JsonNode)d.Name).ToArray()),
                    ["mail"] = view("mail"), ["client"] = view("client"), ["usage"] = view("usage"), ["health"] = view("health"),
                    ["decommission"] = decommission == null ? null : JsonSerializer.SerializeToNode(decommission),
                    ["verdicts"] = SummaryFigures.Verdicts(judged),
                    ["coverage"] = SummaryFigures.CoverageDigest(coverage as Dictionary<string, object>)
                };
                if (!q.Edge)
                {
                    bool? withoutTls = SummaryFigures.ClientsWithoutTls(sql => x.Store.Command(sql), q.StartMs, q.EndMs, q.Servers);
                    if (withoutTls.HasValue) input["withoutTls"] = withoutTls.Value;
                }
                ViewsExt(x)["summary"] = SummaryFigures.Build(input, words.Value);
            }
            catch (Exception error) when (!(error is OperationCanceledException))
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["summary"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The summary of the report is not available (" + reason + ").");
            }
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/summary: the selection.</summary>
        internal static readonly string[] SummaryParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/summary is admitted and timed as an aggregate: it reads the answers of the other views for the selection.</summary>
        internal const bool SummaryAggregate = true;

        /// <summary>A view answer of the selection as a tree; one that the portal refuses (a period too long, rows not counted yet) is not available in the summary.</summary>
        static JsonNode Answer(Func<object> read)
        {
            try { return JsonSerializer.SerializeToNode(read()); }
            catch (ServeError error) { return new JsonObject { ["available"] = false, ["reason"] = error.Code }; }
        }

        /// <summary>
        /// The answers that the result cache of the portal holds for the selection of the summary request: the body of the answer of a route (and of its part) as the
        /// page's own request for the same selection produced it, or null. Set by the portal for the request of the summary only.
        /// </summary>
        internal Func<string, string, byte[]> KeptAnswer;

        /// <summary>The answers of the cache that summaries have reused since the process started (read by the tests).</summary>
        internal static long KeptReads;

        /// <summary>The answer of a route that the result cache holds for the selection, as a tree without its "cached" member, or null.</summary>
        JsonNode Kept(string path, string part)
        {
            byte[] body = KeptAnswer == null ? null : KeptAnswer(path, part);
            if (body == null) return null;
            try
            {
                var kept = JsonNode.Parse(body) as JsonObject;
                if (kept == null) return null;
                kept.Remove("cached");
                System.Threading.Interlocked.Increment(ref KeptReads);
                return kept;
            }
            catch (JsonException) { return null; }
        }

        /// <summary>A view answer for the summary: the one the cache holds for the same selection, else the one that read computes.</summary>
        JsonNode Answer(string path, Func<object> read) { return Kept(path, null) ?? Answer(read); }

        /// <summary>
        /// The Mail flow answer for the summary. The page asks for its two parts (quick and pressure) and the cache keeps each: the parts that it holds are
        /// reused and only the missing one is computed. Nothing in the cache: the whole answer is computed. Parts that do not describe the same servers: the
        /// whole answer is computed.
        /// </summary>
        JsonNode MailAnswer(ServeFilter f)
        {
            var quick = Kept("/api/views/mail", MailFlowView.PartQuick);
            var pressure = Kept("/api/views/mail", MailFlowView.PartPressure);
            if (quick == null && pressure == null) return Answer(() => ViewMail(f));
            quick = quick ?? Answer(() => ViewMailPart(f, MailFlowView.PartQuick));
            pressure = pressure ?? Answer(() => ViewMailPart(f, MailFlowView.PartPressure));
            return SummaryFigures.JoinMailParts(quick as JsonObject, pressure as JsonObject) ?? Answer(() => ViewMail(f));
        }

        /// <summary>The column of the unresolved failures in the rows of the servers.</summary>
        static readonly int UnresolvedColumn = Array.FindIndex(ReportBuilder.ServerColumns, c => c.StartsWith("Unresolved failures:", StringComparison.Ordinal));

        /// <summary>The summary of the views for the selection (at most ModuleSelectionDays), from the answers of the views and the coverage of the logs.</summary>
        internal object Summary(ServeFilter f)
        {
            LimitSelection(f);
            JsonElement? words = null;
            if (!string.IsNullOrEmpty(_options.WebRoot)) words = SummaryFigures.Words(System.IO.Path.Combine(_options.WebRoot, ReportBuilder.TemplateName));
            if (words == null) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "NoHelp" } };

            // The portal of a database of Edge Transport servers only says what an Edge report says: no client access, no usage.
            var scope = Edges(f.To);
            var input = new JsonObject
            {
                ["edge"] = scope.Only,
                ["servers"] = new JsonArray(SourceServers().Where(s => f.Server == null || string.Equals(s, f.Server, StringComparison.OrdinalIgnoreCase)).Select(s => (JsonNode)s).ToArray()),
                ["tables"] = new JsonArray((scope.Only ? new[] { "messages", "smtpclients" } : new[] { "sessions", "issues", "users", "operations", "authentication", "messages", "smtpclients" }).Select(s => (JsonNode)s).ToArray()),
                ["mail"] = f.User != null ? Answer(() => MailFlowView.Unavailable("UserFilter")) : MailAnswer(f),
                ["client"] = scope.Only ? null : Answer("/api/views/client", () => ViewClient(f)),
                ["usage"] = scope.Only ? null : Answer("/api/views/usage", () => ViewUsage(f)),
                ["health"] = Answer("/api/views/health", () => ViewHealth(f))
            };
            if ((_options.DecommissionServers ?? new string[0]).Length > 0) input["decommission"] = Answer("/api/decommission", () => Decommission(f));

            var verdicts = new JsonArray();
            var servers = Answer("/api/overview/servers", () => OverviewServers(f)) as JsonObject;
            var rows = servers != null && servers["servers"] is JsonObject ? ((JsonObject)servers["servers"])["rows"] as JsonArray : null;
            long unresolved = 0;
            if (rows != null)
                foreach (var row in rows)
                {
                    var cells = row is JsonObject ? ((JsonObject)row)["cells"] as JsonArray : null;
                    if (cells == null || cells.Count <= 1 || cells[0] == null) continue;
                    // An Edge Transport server has no usage to judge.
                    if (scope.Servers.Contains(cells[0].ToString(), StringComparer.OrdinalIgnoreCase)) continue;
                    verdicts.Add(new JsonObject { ["server"] = cells[0].DeepClone(), ["verdict"] = cells[1] == null ? null : cells[1].DeepClone() });
                    if (cells.Count > UnresolvedColumn && cells[UnresolvedColumn] != null) unresolved += Convert.ToInt64(cells[UnresolvedColumn].ToJsonString(), CultureInfo.InvariantCulture);
                }
            input["verdicts"] = verdicts;
            // The unresolved failures are counted with the servers, as the report counts them for the Client access view.
            var tiles = input["client"] is JsonObject ? ((JsonObject)input["client"])["tiles"] as JsonObject : null;
            if (rows != null && tiles != null && !tiles.ContainsKey("unresolved")) tiles["unresolved"] = unresolved;
            input["coverage"] = SummaryFigures.CoverageDigest(CoverageOf(f));
            if (f.User == null && !scope.Only)
            {
                bool? withoutTls = SummaryFigures.ClientsWithoutTls(Command, f.From, f.To, f.Server == null ? new string[0] : new[] { f.Server });
                if (withoutTls.HasValue) input["withoutTls"] = withoutTls.Value;
            }
            return SummaryFigures.Build(input, words.Value);
        }

        /// <summary>The parameters of GET /api/coverage: the selection.</summary>
        internal static readonly string[] CoverageParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/coverage is admitted and timed as an aggregate: it reads the list of the log files of the period, one row per file.</summary>
        internal const bool CoverageAggregate = false;

        /// <summary>The coverage of the selection: the servers of the configuration and the servers with a stored log, one line per server and family of logs.</summary>
        Dictionary<string, object> CoverageOf(ServeFilter f)
        {
            var names = new List<string>(SourceServers());
            using (var c = Command("SELECT DISTINCT server COLLATE NOCASE FROM source_file ORDER BY server COLLATE NOCASE;"))
            using (var r = c.ExecuteReader())
                while (r.Read()) { string s = r.IsDBNull(0) ? null : r.GetString(0); if (!string.IsNullOrWhiteSpace(s) && !names.Any(n => string.Equals(n, s, StringComparison.OrdinalIgnoreCase))) names.Add(s); }
            if (f.Server != null) names = names.Where(n => string.Equals(n, f.Server, StringComparison.OrdinalIgnoreCase)).ToList();
            var zone = _options.Zone;
            return OnboardingData.CoverageOf(new OnboardingData.CoverageSelection
            {
                StartMs = f.From, EndMs = f.To, Day0 = TimeUtil.Day(f.From, zone), Day1 = TimeUtil.Day(f.To - 1, zone), Zone = zone, Servers = names,
                Local = ms => ms > 0 ? (object)TimeUtil.ToLocalSeconds(ms, zone) : null,
                Rows = (sql, p) => ReadRows(sql, p)
            });
        }

        IEnumerable<object[]> ReadRows(string sql, Dictionary<string, object> parameters)
        {
            using (var c = Command(sql))
            {
                foreach (var pair in parameters) c.Parameters.AddWithValue(pair.Key, pair.Value ?? DBNull.Value);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var row = new object[r.FieldCount];
                        for (int i = 0; i < row.Length; i++) row[i] = r.IsDBNull(i) ? null : r.GetValue(i);
                        yield return row;
                    }
            }
        }

        /// <summary>What the data covers for the selection (at most ModuleSelectionDays), as ext.onboarding of a report holds it: a line per server and family of logs, one flag per day.</summary>
        internal object Coverage(ServeFilter f)
        {
            LimitSelection(f);
            return CoverageOf(f);
        }
    }
}
