// =============================================================================
//  Exchange Log Report - engine, report onboarding data
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The data of the first-visit help of the report (ReportBuilder.ContributeOnboarding, declared in Engine.Report.cs, is implemented here):
//  the summary sentences ("What this report says"), the coverage of the sources over the period, and the options of the panels. It is
//  written to ext.onboarding of the report description. The wording of the sentences is the one of Report.help.json (summary); this file
//  holds the rules (which variant, which figures, which links), never a text of its own.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ExchangeLogReport
{
    public static partial class ReportBuilder
    {
        static partial void ContributeOnboarding(ReportContext x)
        {
            // The sentences and the strip are drawn by the page: a report without a page carries none.
            if (!x.Request.WriteHtml) return;
            x.Ext["onboarding"] = OnboardingData.Build(x);
        }
    }

    /// <summary>The summary sentences and the coverage of a report, built from the datasets of the report and the files of the store.</summary>
    internal static class OnboardingData
    {
        /// <summary>The kinds of log file of each family of the coverage strip.</summary>
        internal static readonly string[] ClientAccessKinds = { "HttpProxy", "Iis", "MapiBackEnd", "EasBackEnd", "Imap4", "Pop3" };
        internal static readonly string[] MailKinds = { "SmtpReceive", "SmtpSend", "Tracking" };
        internal const string ClientAccess = "ClientAccess", Mail = "Mail";

        // Indexes of the columns of the servers dataset (ReportBuilder.ServerColumns).
        const int ServerName = 0, Verdict = 1, RealUsers = 2, Requests = 3, FailedRequests = 4, Unresolved = 5, SmtpIn = 10, SmtpOut = 11, SmtpRejected = 12, Messages = 13;
        // Indexes of the columns of the clients dataset (BuildClients).
        const int ClientProtocol = 1, ClientName = 2, ClientDeviceId = 4, ClientRequests = 7, ClientAuthentication = 13;

        /// <summary>The first and last day of a period are whole days of the report time zone; a period longer than this has no per-day strip.</summary>
        internal const int MaxStripDays = 3660;

        /// <summary>The value of an option of the request when this engine has the field (the options of the panels are added to the request by the host), else the default.</summary>
        internal static T Option<T>(ReportRequest q, string name, T fallback)
        {
            if (q == null) return fallback;
            try
            {
                var field = typeof(ReportRequest).GetField(name, BindingFlags.Public | BindingFlags.Instance);
                object value = field != null ? field.GetValue(q) : null;
                if (value == null) { var property = typeof(ReportRequest).GetProperty(name, BindingFlags.Public | BindingFlags.Instance); value = property != null ? property.GetValue(q, null) : null; }
                return value is T ? (T)value : fallback;
            }
            catch (Exception) { return fallback; }
        }

        internal static Dictionary<string, object> Build(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            var zone = q.Zone ?? TimeZoneInfo.Utc;
            bool summaryOn = Option(q, "Summary", true);
            string howToRead = Option(q, "HowToRead", "FirstVisit");
            if (!string.Equals(howToRead, "Closed", StringComparison.OrdinalIgnoreCase) && !string.Equals(howToRead, "Off", StringComparison.OrdinalIgnoreCase)) howToRead = "FirstVisit";
            else howToRead = char.ToUpperInvariant(howToRead[0]) + howToRead.Substring(1).ToLowerInvariant();

            var servers = (x.Result.ServerRows ?? new List<object[]>()).ToList();
            var names = servers.Select(r => Text(r[ServerName])).Where(n => n.Length > 0).ToList();
            DateTime first = DayOf(x.Day0), last = DayOf(x.Day1);
            int periodDays = Math.Max(1, (last - first).Days + 1);

            var coverage = ReadCoverage(x, names, first, periodDays, zone);
            var anyDay = new bool[periodDays];
            foreach (var c in coverage) for (int i = 0; i < periodDays; i++) if (c.Days[i]) anyDay[i] = true;
            int withData = anyDay.Count(d => d);

            var data = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true },
                { "periodDays", periodDays },
                { "daysWithoutData", periodDays - withData },
                { "firstDay", x.Day0 },
                { "lastDay", x.Day1 },
                { "options", new Dictionary<string, object>(StringComparer.Ordinal) { { "summary", summaryOn }, { "howToRead", howToRead } } },
                { "coverage", coverage.Select(c => c.ToJson(x.Local)).ToArray() }
            };
            var firstLine = coverage.Where(c => c.FirstMs > 0).OrderBy(c => c.FirstMs).ThenBy(c => c.Server, StringComparer.OrdinalIgnoreCase).FirstOrDefault();
            var lastLine = coverage.Where(c => c.LastMs > 0).OrderByDescending(c => c.LastMs).ThenBy(c => c.Server, StringComparer.OrdinalIgnoreCase).FirstOrDefault();
            if (firstLine != null) data["firstLine"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "time", x.Local(firstLine.FirstMs) }, { "server", firstLine.Server }, { "family", firstLine.Family } };
            if (lastLine != null) data["lastLine"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "time", x.Local(lastLine.LastMs) }, { "server", lastLine.Server }, { "family", lastLine.Family } };

            // History of the counters that start at an upgrade: worth a note only when the period reaches back before it.
            var since = new List<object>();
            foreach (var pair in new[] { Tuple.Create("connections", Store.SmtpConnectionsSinceKey), Tuple.Create("tlsDetail", Store.TlsDetailSinceKey), Tuple.Create("customData", Store.CustomDataSinceKey) })
            {
                long ms = MetadataMs(x, pair.Item2);
                if (ms > q.StartMs) since.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "id", pair.Item1 }, { "time", x.Local(ms) } });
            }
            data["since"] = since.ToArray();

            // The days the details are kept, for the empty state of a list that the retention emptied.
            if (q.DetailCutoffMs > 0)
            {
                long days = (long)Math.Round((DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - q.DetailCutoffMs) / 86400000.0);
                if (days > 0) data["detailDays"] = days;
            }
            var patterns = Option<string[]>(q, "LongRunningPatterns", null);
            if (patterns != null && patterns.Length > 0) data["longRunningPatterns"] = patterns;

            var summary = new List<object>();
            string caution = null;
            if (summaryOn)
            {
                try
                {
                    var help = HelpSummary(q);
                    if (help != null)
                    {
                        var sentences = Sentences(x, help.Value, servers, coverage, first, periodDays, withData, zone);
                        summary.AddRange(sentences.Items);
                        caution = sentences.Caution;
                    }
                }
                catch (Exception e) when (e is IOException || e is InvalidDataException || e is JsonException || e is KeyNotFoundException || e is InvalidOperationException)
                {
                    x.Result.Warnings.Add("The summary of the report is not available (" + e.Message + ").");
                }
            }
            data["summary"] = summary.ToArray();
            data["caution"] = caution;
            return data;
        }

        // ------------------------------------------------------------------ coverage

        internal sealed class Coverage
        {
            public string Server, Family;
            public long FirstMs, LastMs, Lines, Kept, Noise;
            public bool[] Days;
            public bool NoiseOnly { get { return Lines > 0 && Kept == 0; } }
            public Dictionary<string, object> ToJson(Func<long, object> local)
            {
                return new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "server", Server }, { "family", Family },
                    { "first", FirstMs > 0 ? local(FirstMs) : null }, { "last", LastMs > 0 ? local(LastMs) : null },
                    { "days", Days.Select(d => d ? 1 : 0).ToArray() },
                    { "lines", Lines }, { "kept", Kept }, { "noise", Noise }, { "noiseOnly", NoiseOnly }
                };
            }
        }

        /// <summary>One entry per server and family of sources (client access, mail): the files of the store that overlap the period, clamped to it, per day.</summary>
        static List<Coverage> ReadCoverage(ReportBuilder.ReportContext x, List<string> servers, DateTime firstDay, int periodDays, TimeZoneInfo zone)
        {
            var q = x.Request;
            var byKey = new Dictionary<string, Coverage>(StringComparer.OrdinalIgnoreCase);
            var order = new List<Coverage>();
            foreach (var server in servers)
                foreach (var family in q.Edge ? new[] { Mail } : new[] { ClientAccess, Mail })
                {
                    var c = new Coverage { Server = server, Family = family, Days = new bool[periodDays] };
                    byKey[server + "|" + family] = c; order.Add(c);
                }
            var kinds = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var k in ClientAccessKinds) kinds[k] = ClientAccess;
            foreach (var k in MailKinds) kinds[k] = Mail;
            var p = new Dictionary<string, object> { { "@t0", q.StartMs }, { "@t1", q.EndMs } };
            string sql = "SELECT server, kind, first_ms, last_ms, lines, kept, noise FROM source_file WHERE kind IN (" +
                string.Join(",", kinds.Keys.Select(k => "'" + k + "'")) + ") AND COALESCE(first_ms,0) > 0 AND COALESCE(last_ms,0) >= @t0 AND first_ms < @t1;";
            foreach (var r in ReportBuilder.OnboardingRows(x.Store, sql, p))
            {
                string family; Coverage c;
                if (!kinds.TryGetValue(Text(r[1]), out family) || !byKey.TryGetValue(Text(r[0]) + "|" + family, out c)) continue;
                long start = Math.Max(Convert.ToInt64(r[2], CultureInfo.InvariantCulture), q.StartMs), end = Math.Min(Convert.ToInt64(r[3], CultureInfo.InvariantCulture), q.EndMs - 1);
                if (end < start) continue;
                if (c.FirstMs == 0 || start < c.FirstMs) c.FirstMs = start;
                if (end > c.LastMs) c.LastMs = end;
                c.Lines += Number(r[4]); c.Kept += Number(r[5]); c.Noise += Number(r[6]);
                int from = Math.Max(0, (TimeUtil.ToLocal(start, zone).Date - firstDay).Days), to = Math.Min(periodDays - 1, (TimeUtil.ToLocal(end, zone).Date - firstDay).Days);
                for (int i = from; i <= to; i++) c.Days[i] = true;
            }
            return order;
        }

        static long MetadataMs(ReportBuilder.ReportContext x, string key)
        {
            foreach (var r in ReportBuilder.OnboardingRows(x.Store, "SELECT value FROM metadata WHERE key=@k;", new Dictionary<string, object> { { "@k", key } }))
            {
                long ms;
                if (long.TryParse(Text(r[0]), NumberStyles.Integer, CultureInfo.InvariantCulture, out ms)) return ms;
            }
            return 0;
        }

        // ------------------------------------------------------------------ sentences

        internal sealed class SentenceSet { public List<object> Items = new List<object>(); public string Caution; }

        /// <summary>The summary part of Report.help.json, next to the template of the report; null when the report has no template (nothing to read the wording from).</summary>
        static JsonElement? HelpSummary(ReportRequest q)
        {
            if (string.IsNullOrEmpty(q.TemplatePath)) return null;
            string text = ReportBuilder.TemplateData(q.TemplatePath, ReportBuilder.HelpFileName);
            var doc = JsonDocument.Parse(text);
            JsonElement summary;
            if (!doc.RootElement.TryGetProperty("summary", out summary) || summary.ValueKind != JsonValueKind.Object) return null;
            return summary.Clone();
        }

        static string Word(JsonElement parent, string name)
        {
            JsonElement value;
            if (!parent.TryGetProperty(name, out value) || value.ValueKind != JsonValueKind.String) throw new KeyNotFoundException("Report.help.json: summary text '" + name + "' is missing.");
            return value.GetString();
        }

        static string Fill(string template, params object[] pairs)
        {
            string text = template;
            for (int i = 0; i + 1 < pairs.Length; i += 2)
                text = text.Replace("{" + pairs[i] + "}", Convert.ToString(pairs[i + 1], CultureInfo.InvariantCulture));
            return text;
        }

        static string Count(long n) { return n.ToString("N0", CultureInfo.InvariantCulture); }

        /// <summary>The sentence with the number one agreed with its word (1 server, not 1 servers): the pairs come from the help file.</summary>
        static string Agree(string text, JsonElement summary)
        {
            // "a 8-day period" reads "an 8-day period" (8, 11, 18, 80 to 89).
            text = Regex.Replace(text, @"\ba (?=(?:8\d?|11|18)-day)", "an ");
            JsonElement table;
            if (!summary.TryGetProperty("singular", out table) || table.ValueKind != JsonValueKind.Array) return text;
            foreach (var pair in table.EnumerateArray())
            {
                if (pair.ValueKind != JsonValueKind.Array || pair.GetArrayLength() != 2) continue;
                text = Regex.Replace(text, @"(?<![\d.,])1 " + Regex.Escape(pair[0].GetString()), "1 " + pair[1].GetString().Replace("$", "$$"));
            }
            return text;
        }

        static object Item(string id, string text, JsonElement summary, params string[][] links)
        {
            text = Agree(text.Replace("**", ""), summary);
            var list = new List<object>();
            foreach (var l in links)
            {
                if (l == null) continue;
                string linkText = Agree(l[0], summary);
                if (linkText.Length > 0 && text.IndexOf(linkText, StringComparison.Ordinal) >= 0)
                    list.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "text", linkText }, { "tab", l[1] }, { "filter", l.Length > 2 ? l[2] : "" } });
            }
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "id", id }, { "text", text }, { "links", list.ToArray() } };
        }

        static string ProtocolName(string protocol)
        {
            switch ((protocol ?? "").ToLowerInvariant())
            {
                case "mapi": return "MAPI";
                case "eas": return "ActiveSync";
                case "ews": return "EWS";
                case "owa": return "OWA";
                case "imap4": return "IMAP4";
                case "pop3": return "POP3";
                case "rpchttp": return "RpcHttp";
                default: return protocol ?? "";
            }
        }

        /// <summary>
        /// The five sentences of the summary and the caution. Rules (thresholds listed in the developer guide): a part with a zero count is left out;
        /// an Edge report has no client access, so its sentences on clients and problems are left out; the sentence on the mail says so when no mail log
        /// of any server overlaps the period; the caution names every server whose verdict is No real usage.
        /// </summary>
        static SentenceSet Sentences(ReportBuilder.ReportContext x, JsonElement summary, List<object[]> servers, List<Coverage> coverage, DateTime firstDay, int periodDays, int withData, TimeZoneInfo zone)
        {
            var q = x.Request;
            var set = new SentenceSet();
            Func<string, Dataset> dataset = name => x.Sets.FirstOrDefault(d => d != null && d.Name == name);
            bool has(string name) { return dataset(name) != null; }
            Func<long, string> when = ms => TimeUtil.Format(ms, zone, "yyyy-MM-dd HH:mm");

            // What was read.
            var read = summary.GetProperty("read");
            var serverNames = servers.Select(r => Text(r[ServerName])).Where(n => n.Length > 0).ToList();
            long firstMs = coverage.Where(c => c.FirstMs > 0).Select(c => c.FirstMs).DefaultIfEmpty(0).Min(), lastMs = coverage.Where(c => c.LastMs > 0).Select(c => c.LastMs).DefaultIfEmpty(0).Max();
            string shown = serverNames.Count > 6 ? string.Join(", ", serverNames.Take(6)) + " +" + (serverNames.Count - 6) : string.Join(", ", serverNames);
            string serversText = Count(serverNames.Count) + " servers";
            if (firstMs > 0)
            {
                string text = Fill(Word(read, "template"), "n", Count(serverNames.Count), "names", shown, "first", when(firstMs), "last", when(lastMs));
                int missing = periodDays - withData;
                text += " " + (missing > 0 ? Fill(Word(read, "gaps"), "d", Count(withData), "p", Count(periodDays), "g", Count(missing)) : Word(read, "complete"));
                set.Items.Add(Item("read", text, summary, new[] { serversText, "overview" }));
            }
            else
            {
                string text = Fill(Word(read, "template"), "n", Count(serverNames.Count), "names", shown, "first", "-", "last", "-");
                set.Items.Add(Item("read", text, summary, new[] { serversText, "overview" }));
            }

            long users = has("users") ? dataset("users").Rows.Count : 0;
            long requests = servers.Sum(r => Number(r[Requests])), failed = servers.Sum(r => Number(r[FailedRequests])), unresolved = servers.Sum(r => Number(r[Unresolved]));

            // Who uses them.
            var who = summary.GetProperty("who");
            if (q.Edge) set.Items.Add(Item("who", Word(who, "edge"), summary));
            else if (users == 0) set.Items.Add(Item("who", Word(who, "none"), summary));
            else
            {
                var parts = new List<string>();
                foreach (var r in servers)
                {
                    long n = Number(r[RealUsers]);
                    string name = Text(r[ServerName]);
                    parts.Add(n > 0 ? Fill(Word(who, "serves"), "server", name, "n", Count(n)) : Fill(Word(who, "nobody"), "server", name, "verdict", Text(r[Verdict])));
                }
                string text = Fill(Word(who, "template"), "u", Count(users), "r", Count(requests)) + (parts.Count > 0 ? " " + string.Join(", ", parts) + "." : "");
                set.Items.Add(Item("who", text, summary, new[] { Count(users) + " accounts", "users" }));
            }

            // With what.
            if (!q.Edge)
            {
                var item = ClientsSentence(summary, dataset("clients"), dataset("smtpclients"), has("authentication"), has("smtpclients"));
                if (item != null) set.Items.Add(item);
            }

            // Mail.
            var mail = summary.GetProperty("mail");
            if (!coverage.Any(c => c.Family == Mail && c.Lines > 0))
                set.Items.Add(Item("mail", Word(mail, "none"), summary));
            else
            {
                long messages = servers.Sum(r => Number(r[Messages])), received = servers.Sum(r => Number(r[SmtpIn])), sent = servers.Sum(r => Number(r[SmtpOut])), refused = servers.Sum(r => Number(r[SmtpRejected]));
                string text = Fill(Word(mail, "template"), "m", Count(messages), "in", Count(received), "out", Count(sent), "x", Count(refused));
                set.Items.Add(Item("mail", text, summary, has("messages") ? new[] { Count(messages) + " messages", "messages" } : null));
            }

            // Problems.
            if (!q.Edge)
            {
                var problems = summary.GetProperty("problems");
                if (failed == 0) set.Items.Add(Item("problems", Word(problems, "none"), summary));
                else
                {
                    double rate = requests > 0 ? 100.0 * failed / requests : 0;
                    string percent = rate < 0.1 ? "<0.1" : rate.ToString("0.0", CultureInfo.InvariantCulture);
                    bool tab = has("issues");
                    string text = Fill(Word(problems, tab ? "template" : "templateNoTab"), "p", percent, "k", Count(unresolved));
                    set.Items.Add(Item("problems", text, summary, tab ? new[] { Word(problems, "linkText"), "issues" } : null));
                }
            }

            // The caution: a server without real usage.
            if (!q.Edge)
            {
                var unused = servers.Where(r => Text(r[Verdict]) == "No real usage").Select(r => Text(r[ServerName])).ToList();
                if (unused.Count > 0) set.Caution = Agree(Fill(Word(summary, "caution"), "server", string.Join(", ", unused)).Replace("**", ""), summary);
            }
            return set;
        }

        /// <summary>
        /// "With what": the client most used (by requests, with its protocol unless the name carries one already), the phones and tablets (distinct
        /// ActiveSync device ids, those with a Basic authentication counted apart), the applications (distinct client names of EWS requests that are neither
        /// Outlook nor unknown) and the SMTP clients without TLS. Null when no part remains.
        /// </summary>
        static object ClientsSentence(JsonElement summary, Dataset clients, Dataset smtpClients, bool hasAuthenticationTab, bool hasSmtpTab)
        {
            var node = summary.GetProperty("clients");
            var parts = new List<string>();
            var links = new List<string[]>();
            if (clients != null)
            {
                var byClient = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
                var devices = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
                var applications = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var r in clients.Rows)
                {
                    string protocol = Text(r[ClientProtocol]), name = Text(r[ClientName]);
                    if (name.Length > 0) { string key = name + "\u0001" + protocol; long n; byClient.TryGetValue(key, out n); byClient[key] = n + Number(r[ClientRequests]); }
                    if (string.Equals(protocol, "Eas", StringComparison.OrdinalIgnoreCase) && Text(r[ClientDeviceId]).Length > 0)
                    {
                        bool basic = (Text(r[ClientAuthentication]) + ", ").IndexOf("Basic,", StringComparison.OrdinalIgnoreCase) >= 0;
                        bool known; devices.TryGetValue(Text(r[ClientDeviceId]), out known); devices[Text(r[ClientDeviceId])] = known || basic;
                    }
                    if (string.Equals(protocol, "Ews", StringComparison.OrdinalIgnoreCase) && name.Length > 0 && !name.StartsWith("Outlook", StringComparison.OrdinalIgnoreCase) && !string.Equals(name, "Unknown", StringComparison.OrdinalIgnoreCase))
                        applications.Add(name);
                }
                if (byClient.Count > 0)
                {
                    var top = byClient.OrderByDescending(p => p.Value).ThenBy(p => p.Key, StringComparer.Ordinal).First().Key.Split('\u0001');
                    parts.Add(top[0].IndexOf('(') >= 0 ? Fill(Word(node, "mostlyNamed"), "family", top[0]) : Fill(Word(node, "mostly"), "family", top[0], "protocol", ProtocolName(top[1])));
                }
                if (devices.Count > 0)
                {
                    int basic = devices.Count(d => d.Value);
                    parts.Add(basic > 0 ? Fill(Word(node, "phonesPassword"), "n", Count(devices.Count), "b", Count(basic)) : Fill(Word(node, "phones"), "n", Count(devices.Count)));
                    if (hasAuthenticationTab) links.Add(new[] { Count(devices.Count) + " phones or tablets (ActiveSync)", "authentication" });
                }
                if (applications.Count > 0) parts.Add(Fill(Word(node, "applications"), "n", Count(applications.Count)));
            }
            if (smtpClients != null)
            {
                int column = smtpClients.Columns.FindIndex(c => string.Equals(c.Name, "TLS", StringComparison.OrdinalIgnoreCase));
                long without = 0;
                if (column >= 0) foreach (var r in smtpClients.Rows) if (string.Equals(Text(r[column]), "No", StringComparison.OrdinalIgnoreCase)) without++;
                if (without > 0)
                {
                    parts.Add(Fill(Word(node, "smtpNoTls"), "n", Count(without)));
                    if (hasSmtpTab) links.Add(new[] { Count(without) + " SMTP clients send mail without TLS", "smtpclients" });
                }
            }
            if (parts.Count == 0) return null;
            // A link text is the figure and its noun as the sentence writes them; a link that the sentence does not contain is dropped.
            return Item("clients", Fill(Word(node, "template"), "parts", string.Join("; ", parts)), summary, links.ToArray());
        }

        // ------------------------------------------------------------------ small helpers

        static string Text(object v)
        {
            if (v == null) return "";
            return Convert.ToString(v, CultureInfo.InvariantCulture) ?? "";
        }

        static long Number(object v)
        {
            if (v == null) return 0;
            try { return Convert.ToInt64(v, CultureInfo.InvariantCulture); } catch (Exception) { return 0; }
        }

        static DateTime DayOf(string day)
        {
            DateTime d;
            return DateTime.TryParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out d) ? d.Date : DateTime.UtcNow.Date;
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>The rows of a statement over the store of the report (the reader of the report builder).</summary>
        internal static IEnumerable<object[]> OnboardingRows(Store store, string sql, Dictionary<string, object> parameters) { return Rows(store, sql, parameters); }
    }
}
