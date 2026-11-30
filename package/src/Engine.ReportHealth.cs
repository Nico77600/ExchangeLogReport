// =============================================================================
//  Exchange Log Report - engine, report of the health of the host
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The state of the collection host in the report header (ReportBuilder.ContributeHealth, declared in Engine.Report.cs, is implemented here):
//  the scheduled tasks and the age of the Discover directory, as the host script read them, copied to ext.health; the connectors and transport
//  rule identifiers that the logs name and the latest Discover snapshot does not know are added from the directory lookup.
//  The host script reads the task scheduler (numbers, never message text) and hands the result over as JSON text in ReportRequest.Health.
// =============================================================================
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;

namespace ExchangeLogReport
{
    public static partial class ReportBuilder
    {
        const int HealthMaxChars = 262144, HealthMaxDepth = 6, HealthMaxText = 2000, HealthMaxItems = 200, HealthMaxKey = 64, HealthUnknownKept = 50, HealthUnknownNamed = 10;
        const string HealthDiscoverCommand = ".\\Run-Collector.cmd -Mode Discover";

        static partial void ContributeHealth(ReportContext x)
        {
            Dictionary<string, object> health = ParseHostHealth(x.Request.Health);
            if (health == null) return;
            AddUnknownDirectoryObjects(x, health);
            x.Ext["health"] = health;
        }

        /// <summary>The health text of the host, validated and rebuilt as plain objects (bounded depth, items and text); null when there is none.</summary>
        internal static Dictionary<string, object> ParseHostHealth(string json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            if (json.Length > HealthMaxChars) throw new InvalidDataException("The health data of the host is larger than " + HealthMaxChars + " characters.");
            using (var doc = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = HealthMaxDepth + 2 }))
            {
                if (doc.RootElement.ValueKind != JsonValueKind.Object) throw new InvalidDataException("The health data of the host is not a JSON object.");
                return (Dictionary<string, object>)HealthValue(doc.RootElement, 0);
            }
        }

        static object HealthValue(JsonElement e, int depth)
        {
            if (depth > HealthMaxDepth) throw new InvalidDataException("The health data of the host is nested too deeply.");
            switch (e.ValueKind)
            {
                case JsonValueKind.Object:
                    var map = new Dictionary<string, object>(StringComparer.Ordinal);
                    foreach (var p in e.EnumerateObject())
                    {
                        if (map.Count >= HealthMaxItems) break;
                        map[HealthText(p.Name, HealthMaxKey)] = HealthValue(p.Value, depth + 1);
                    }
                    return map;
                case JsonValueKind.Array:
                    var list = new List<object>();
                    foreach (var item in e.EnumerateArray())
                    {
                        if (list.Count >= HealthMaxItems) break;
                        list.Add(HealthValue(item, depth + 1));
                    }
                    return list;
                case JsonValueKind.String: return HealthText(e.GetString(), HealthMaxText);
                case JsonValueKind.Number:
                    long whole;
                    return e.TryGetInt64(out whole) ? (object)whole : e.GetDouble();
                case JsonValueKind.True: return true;
                case JsonValueKind.False: return false;
                default: return null;
            }
        }

        /// <summary>Text capped to a length, with the control characters and the Unicode line separators replaced by '?'.</summary>
        static string HealthText(string text, int max)
        {
            if (text == null) return null;
            if (text.Length > max) text = text.Substring(0, max);
            var sb = new StringBuilder(text.Length);
            foreach (char c in text)
                sb.Append(c < ' ' || (c >= '\u007F' && c <= '\u009F') || c == (char)0x2028 || c == (char)0x2029 ? '?' : c);
            return sb.ToString();
        }

        /// <summary>Adds what the logs name and the latest Discover snapshot does not know to the discover entry, with the sentence of the report header.</summary>
        static void AddUnknownDirectoryObjects(ReportContext x, Dictionary<string, object> health)
        {
            var seen = DirectoryLookup.Read(x.Store).UnknownSeen;
            if (seen == null || seen.Count == 0) return;
            var discover = health.ContainsKey("discover") ? health["discover"] as Dictionary<string, object> : null;
            if (discover == null) { discover = new Dictionary<string, object>(StringComparer.Ordinal); health["discover"] = discover; }
            var unknown = discover.ContainsKey("unknown") ? discover["unknown"] as List<object> : null;
            if (unknown == null) { unknown = new List<object>(); discover["unknown"] = unknown; }
            var known = new HashSet<string>(unknown.OfType<string>(), StringComparer.OrdinalIgnoreCase);
            foreach (string value in seen.OrderBy(s => s, StringComparer.OrdinalIgnoreCase))
            {
                if (unknown.Count >= HealthUnknownKept) break;
                string clean = HealthText(value, HealthMaxKey * 2);
                if (!string.IsNullOrEmpty(clean) && known.Add(clean)) unknown.Add(clean);
            }
            if (unknown.Count == 0) return;
            var named = unknown.OfType<string>().Take(HealthUnknownNamed).ToList();
            string list = string.Join(", ", named) + (unknown.Count > named.Count ? " and " + (unknown.Count - named.Count) + " more" : "");
            var messages = discover.ContainsKey("messages") ? discover["messages"] as List<object> : null;
            if (messages == null) { messages = new List<object>(); discover["messages"] = messages; }
            messages.Add(new Dictionary<string, object>(StringComparer.Ordinal) {
                { "case", "UnknownObjects" },
                { "text", "The logs name " + unknown.Count + " connectors or transport rules that the last Discover does not know: " + list + ". Run `" + HealthDiscoverCommand + "` again." }
            });
        }
    }
}
