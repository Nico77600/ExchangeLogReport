// Drives the chronology of the engine from cases that do not depend on it, so that the same cases can be run through two builds of the engine and
// the output compared. A case is a JSON object: the events and the SMTP sessions of a message as the report reads them, the settings the report
// builds (collected servers, mail flow rules, Edge servers, rule names) and the result of the result model. The engine is reached by reflection: its
// types are internal. Compiled by Add-Type from the tests; nothing here is part of the package.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;

public sealed class ChronologyHarness
{
    const BindingFlags All = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static;
    readonly Assembly _engine;
    readonly Type _builder, _route, _journey, _settings, _result, _sending, _recipient, _rules, _family, _code, _marks;
    readonly MethodInfo _build, _withConfiguration, _localSeconds, _parseBook;
    readonly FieldInfo _settingsText;
    readonly TimeZoneInfo _zone;
    readonly string _reasons;
    readonly object _book;

    public ChronologyHarness(Assembly engine, string reasonsJson, TimeZoneInfo zone)
    {
        _engine = engine; _zone = zone; _reasons = reasonsJson;
        const BindingFlags nested = BindingFlags.Public | BindingFlags.NonPublic;
        _builder = engine.GetType("ExchangeLogReport.ReportBuilder", true);
        _route = _builder.GetNestedType("RouteBuilder", nested);
        _journey = _builder.GetNestedType("Journey", nested);
        _settings = _builder.GetNestedType("ChronologySettings", nested);
        _result = engine.GetType("ExchangeLogReport.MessageResult", true);
        _sending = engine.GetType("ExchangeLogReport.Sending", true);
        _recipient = engine.GetType("ExchangeLogReport.RecipientResult", true);
        _rules = engine.GetType("ExchangeLogReport.MailFlowRules", true);
        _family = engine.GetType("ExchangeLogReport.ResultFamily", true);
        _code = engine.GetType("ExchangeLogReport.ResultCode", true);
        _marks = engine.GetType("ExchangeLogReport.MessageMarks", true);
        _build = _route.GetMethods(All).First(m => m.Name == "Build" && m.GetParameters().Length == 8);
        _withConfiguration = _rules.GetMethod("WithConfiguration");
        _localSeconds = engine.GetType("ExchangeLogReport.TimeUtil", true).GetMethod("ToLocalSeconds");
        _settingsText = _settings.GetField("Text", All);
        if (_settingsText != null)
        {
            var text = _builder.GetNestedType("ChronologyText", nested);
            _book = text.GetMethod("Parse", All).Invoke(null, new object[] { reasonsJson });
        }
    }

    static string Str(JsonElement e) { return e.ValueKind == JsonValueKind.Null ? null : e.GetString(); }

    static object Cell(JsonElement e)
    {
        switch (e.ValueKind)
        {
            case JsonValueKind.Null: return null;
            case JsonValueKind.Number: return e.GetInt64();
            case JsonValueKind.String: return e.GetString();
            default: throw new InvalidOperationException("A cell is a string, a number or null.");
        }
    }

    static string Short(string host)
    {
        if (string.IsNullOrEmpty(host)) return "";
        int dot = host.IndexOf('.');
        return (dot < 0 ? host : host.Substring(0, dot)).ToLowerInvariant();
    }

    static string ClockOfSeconds(long seconds) { return TimeSpan.FromSeconds(((seconds % 86400) + 86400) % 86400).ToString(@"hh\:mm\:ss", CultureInfo.InvariantCulture); }

    object Enum(Type type, string name)
    {
        return System.Enum.Parse(type, name, false);
    }

    /// <summary>Runs one case; returns what the engine writes for the chronology (null when it writes none).</summary>
    public string Run(string caseJson)
    {
        using (var doc = JsonDocument.Parse(caseJson))
        {
            var c = doc.RootElement;
            var journey = Activator.CreateInstance(_journey);
            var events = (List<object[]>)_journey.GetField("Events").GetValue(journey);
            long first = long.MaxValue, last = 0;
            foreach (var row in c.GetProperty("events").EnumerateArray())
            {
                var cells = row.EnumerateArray().Select(Cell).ToArray();
                events.Add(cells);
                long t = (long)cells[1];
                if (t < first) first = t;
                if (t > last) last = t;
                if (_journey.GetField("MessageId").GetValue(journey) == null) { _journey.GetField("MessageId").SetValue(journey, cells[0]); }
                if (_journey.GetField("Sender").GetValue(journey) == null) _journey.GetField("Sender").SetValue(journey, cells[6]);
                if (_journey.GetField("Subject").GetValue(journey) == null) _journey.GetField("Subject").SetValue(journey, cells[11]);
                if (_journey.GetField("Direction").GetValue(journey) == null) _journey.GetField("Direction").SetValue(journey, cells[17]);
            }
            _journey.GetField("First").SetValue(journey, first); _journey.GetField("Last").SetValue(journey, last);
            var sessions = new List<object[]>();
            foreach (var row in c.GetProperty("sessions").EnumerateArray()) sessions.Add(row.EnumerateArray().Select(Cell).ToArray());
            var collected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var s in c.GetProperty("collected").EnumerateArray()) collected.Add(Short(s.GetString()));
            // The report adds every server the message went through to the servers whose logs are available.
            foreach (var e in events) collected.Add(Short((string)e[2]));

            var settings = Activator.CreateInstance(_settings);
            if (_settingsText != null) _settingsText.SetValue(settings, _book);
            if (!c.GetProperty("noRules").GetBoolean())
            {
                var rules = Activator.CreateInstance(_rules);
                rules = _withConfiguration.Invoke(rules, new object[] { c.GetProperty("domains").EnumerateArray().Select(Str).ToArray(), new string[0], c.GetProperty("servers").EnumerateArray().Select(Str).ToArray() });
                _settings.GetField("Rules").SetValue(settings, rules);
            }
            var edge = c.GetProperty("edge").EnumerateArray().Select(Str).ToArray();
            if (edge.Length > 0) _settings.GetField("IsEdge").SetValue(settings, (Func<string, bool>)(h => edge.Contains(h, StringComparer.OrdinalIgnoreCase)));
            var ruleName = c.GetProperty("ruleName");
            if (ruleName.ValueKind == JsonValueKind.String) { string n = ruleName.GetString(); _settings.GetField("RuleName").SetValue(settings, (Func<string, string>)(g => n)); }

            var r = c.GetProperty("result");
            var result = Activator.CreateInstance(_result);
            _result.GetField("Family").SetValue(result, Enum(_family, r.GetProperty("family").GetString()));
            _result.GetField("Code").SetValue(result, Enum(_code, r.GetProperty("code").GetString()));
            _result.GetField("Marks").SetValue(result, System.Enum.ToObject(_marks, r.GetProperty("marks").GetInt32()));
            _result.GetField("Sendings").SetValue(result, r.GetProperty("sendings").GetInt32());
            _result.GetField("ReportOf").SetValue(result, Str(r.GetProperty("reportOf")));
            _result.GetField("ReportedBy").SetValue(result, Str(r.GetProperty("reportedBy")));
            var list = _result.GetField("SendingList").GetValue(result);
            int number = 0;
            foreach (var s in r.GetProperty("sendingList").EnumerateArray())
            {
                var sending = Activator.CreateInstance(_sending);
                number++;
                _sending.GetField("Number").SetValue(sending, s.GetProperty("number").GetInt32());
                _sending.GetField("StartMs").SetValue(sending, s.GetProperty("start").GetInt64());
                var recipients = _sending.GetField("Recipients").GetValue(sending);
                foreach (var p in s.GetProperty("recipients").EnumerateArray())
                {
                    var rr = Activator.CreateInstance(_recipient);
                    _recipient.GetField("Address").SetValue(rr, p[0].GetString());
                    _recipient.GetField("Code").SetValue(rr, Enum(_code, p[1].GetString()));
                    recipients.GetType().GetMethod("Add").Invoke(recipients, new[] { rr });
                }
                list.GetType().GetMethod("Add").Invoke(list, new[] { sending });
            }

            var zone = _zone; var seconds = _localSeconds;
            Func<long, object> local = ms => ms > 0 ? (object)(long)seconds.Invoke(null, new object[] { ms, zone }) : null;
            Func<long, string> clock = ms => ClockOfSeconds(ms > 0 ? (long)seconds.Invoke(null, new object[] { ms, zone }) : 0);
            var args = new object[] { journey, sessions, collected, local, clock, settings, result, null };
            try { _build.Invoke(null, args); }
            catch (TargetInvocationException e) { throw e.InnerException; }
            return (string)args[7];
        }
    }
}

/// <summary>The cases that are made, not read: messages of every kind of event, with hostile values, from a seed.</summary>
public static class ChronologyCases
{
    sealed class Random64
    {
        ulong _s;
        public Random64(ulong seed) { _s = seed * 0x9E3779B97F4A7C15UL + 0x1234567UL; if (_s == 0) _s = 1; }
        public ulong Next() { _s ^= _s >> 12; _s ^= _s << 25; _s ^= _s >> 27; return _s * 0x2545F4914F6CDD1DUL; }
        public int Int(int n) { return (int)(Next() % (ulong)n); }
        public bool Chance(int percent) { return Int(100) < percent; }
        public T Pick<T>(IList<T> list) { return list[Int(list.Count)]; }
    }

    static readonly string[] Servers = { "EXCH01", "EXCH02", "EXCH03", "EDGE01" };
    static readonly string[] ServerHosts = { "exch01.contoso.com", "exch02.contoso.com", "exch03.contoso.com", "edge01.contoso.com", "mx1.fabrikam.example", "smtp.relay.example.net", "mx.cloud.example.org",
        "10.20.0.12", "2001:db8::25", "relay-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.example.net", "EXCH02.CONTOSO.COM", "1.2.3", "0x7f.1", "" };
    static readonly string[] Clients = { "mx1.fabrikam.example", "exch01.contoso.com", "EXCH02", "203.0.113.5", "mail.partner.example", "edge01.contoso.com", "relay-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.example.net", "[2001:db8::1]", "<script>alert(1)</script>.example", "" };
    static readonly string[] Connectors = { "Intra-Organization SMTP Send Connector", "Outbound to Internet", "Outbound to Office 365 - 1a2b3c4d", "EdgeSync - Inbound to Default-First-Site", "Inbound Proxy 1",
        "Client Frontend EXCH01", "Default EXCH01", "Anonymous Relay", "Connector with a very long name that goes on and on and on and on and on and on and on and on and on and on and on and on", "" };
    static readonly string[] Statuses = {
        "250 2.1.5 RESOLVER.GRP.Expanded; list expanded", "250 2.0.0 Delivered", "250 2.6.0 Queued mail for delivery", "250 2.6.0 <abc@x>; Queued", "550 5.1.1 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup",
        "550 5.7.1 TRANSPORT.RULES.RejectMessage; the message was rejected by organization policy", "554 5.2.2 mailbox full", "552 5.2.2 QuotaExceeded.MailboxFull", "550 5.4.1 Recipient address rejected: Access denied",
        "451 4.4.0 Primary target IP address responded with: \"421 4.4.1 Connection timed out.\" Attempted failover to alternate host, but that did not succeed.", "[{LED=250 2.1.5 RESOLVER.GRP.Expanded};{MSG=};{FQDN=};{IP=};{LRT=}]",
        "[{LRT=};{LED=432 4.3.2 STOREDRV.Deliver; recipient thread limit exceeded};{FQDN=exch01.contoso.com};{IP=10.0.0.1};{LRT=}]", "[{LED=451 4.7.0 dynamic mailbox database throttling}];retryinterval=00:15:00.123",
        "DefaultFolderType:DeletedItems", "DefaultFolderType:SentItems", "DefaultFolderType:JunkEmail", "DefaultFolderType:Inbox", "DefaultFolderType:ConversationHistory", "ABCDEF1234567890;2026-11-19T10:00:00.000Z;ClientSubmitTime:2026-11-19T09:59:59.000Z",
        "Archive Folder", "'My;Folder'", "2026-11-19T10:00:00.000Z", "ClientSubmitTime:2026-11-19T09:59:59.000Z", "250 2.1.5 RESOLVER.OOF.IntToExt; out of office", "250 2.1.5 RESOLVER.OOF.ExtToInt", "250 2.1.5 RESOLVER.MSGTYPE.AR; auto reply",
        "250 2.1.5 RESOLVER.MSGTYPE.AF; auto forward", "250 2.1.5 RESOLVER.MER.Suppressed", "QUEUE.Expired; message expired", "550 5.7.133 RESOLVER.RST.SenderNotAuthenticatedForGroup", "450 4.7.1 STARTTLS TLS handshake encrypt failed",
        "4.4.7 message waited too long", "550 5.7.54 relay denied", "550 5.7.57 sign in first", "550 5.4.14 hop count exceeded", "QUEUE.TransportAgent; deleted", "StoreDriver.Rules; rule deleted", "SharedMailboxSentItemsAgent", "Delay DSN generated",
        "Delivery DSN: relay success", "non-delivery report", "5.1.1 and 5.2.2 together", "\u00e95.1.1", "x5.1.1y", "5.1.1", "", "250", "2xx", "250 \u0663\u0663", "   ", "\u0001ctrl\u0002 chars", "very long " };
    static readonly string[] Contexts = { "Rules", "forward to ceo@contoso.com", "Redirect by transport rule", "MDB:abc;Rule", "Resubmit by agent", "Mailbox rule", "", "Quarantine", "EdgeSync" };
    static readonly string[] SourceNames = { "SMTP", "STOREDRIVER", "AGENT", "ROUTING", "DSN", "MAILBOXRULE", "SMTP", "STOREDRIVER", "", "ADMIN" };
    static readonly string[] Subjects = { "Quarterly figures", "Invitation", "Re: lunch" };
    static readonly string[] Names = { "Alice", "bob", "carol", "Dave", "\u00e9rica", "\u0130smail", "\u0131van", "stra\u00dfe", "\u00c5SA", "\u01c5emal", "\u03a3\u0399\u03a3\u03a5\u03a6\u039f\u03a3", "dmitry", "ABC", "x" };
    static readonly string[] Domains = { "contoso.com", "CONTOSO.COM", "fabrikam.example", "partner.example", "mail.contoso.com", "sub.fabrikam.example", "outside.example.org", "1.2.3.4", "xn--bcher-kva.example", "[10.0.0.1]" };
    static readonly string[] Events = { "RECEIVE", "SUBMIT", "RESUBMIT", "AGENTINFO", "EXPAND", "RESOLVE", "REDIRECT", "TRANSFER", "SEND", "SENDEXTERNAL", "DEFER", "SUBMITDEFER", "RESUBMITDEFER", "DELIVER", "DUPLICATEDELIVER",
        "FAIL", "DELIVERFAIL", "SUBMITFAIL", "RESUBMITFAIL", "DSN", "DROP", "INITMESSAGECREATED", "MODERATORAPPROVE", "MODERATORREJECT", "MODERATIONEXPIRE", "POISONMESSAGE", "BADMAIL", "THROTTLE", "PROCESS", "PROCESSMEETINGMESSAGE",
        "NOTIFYMAPI", "LOAD", "SUPPRESSED", "DUPLICATEEXPAND", "DUPLICATEREDIRECT", "HARECEIVE", "HADISCARD", "HAREDIRECT", "HAREDIRECTFAIL", "SOMETHINGNEW", "UnknownEvent\u0007 with <b>markup</b>", "" };
    static readonly string[] Codes = { "Unknown", "DeliveredToMailbox", "DuplicateIgnored", "NextHop", "NextHopOutside", "NextHopExchangeOnline", "NextHopEdge", "CollectedServerNoEvent", "ReceivedNoLaterEvent", "DelayedInQueue",
        "AwaitingModeration", "InProgress", "RejectedByTransportRule", "RejectedByDestination", "RecipientNotFound", "MailboxFull", "NotAllowed", "Expired", "ModeratorRejected", "ModerationExpired", "DeletedByRuleOrAgent", "Poison",
        "CouldNotBeDelivered", "SuppressedByDesign", "SmtpRejected", "SmtpRetryAsked", "SmtpNotCompleted", "ListExpanded", "AddressResolved", "Redirected" };
    static readonly int[] MarkBits = { 1, 2, 4, 8, 16, 32, 256, 512, 1024, 2048 };

    // The first of a day near the end of summer time in Central Europe, so that the clock of some messages changes its offset.
    const long Base = 1792884000000L - 3600000L * 3;

    static string Address(Random64 r, int style)
    {
        if (style == 0) return Pick(r, Names).ToLowerInvariant() + r.Int(40) + "@" + Pick(r, new[] { "contoso.com", "contoso.com", "contoso.com", "fabrikam.example", "partner.example" });
        if (style == 1) return Pick(r, Names) + r.Int(8) + "@" + Pick(r, Domains);
        if (style == 2) return "list" + r.Int(6) + "@contoso.com";
        var hostile = new[] { "a<script>alert(1)</script>@contoso.com", "rtl\u202eevil@contoso.com", new string('x', 40 + r.Int(300)) + "@contoso.com", "ctl\u0001\u0002@contoso.com", "tab\tspace @contoso.com",
            "emoji\ud83d\ude00@contoso.com", "\u2028sep@contoso.com", "quote\"back\\slash@contoso.com", "nolocal@", "@nodomain", "user@" + new string('d', 100) + ".example", "AMPERSAND&<>@contoso.com" };
        return Pick(r, hostile);
    }

    static T Pick<T>(Random64 r, IList<T> list) { return r.Pick(list); }

    sealed class Case
    {
        public List<object[]> Events = new List<object[]>(), Sessions = new List<object[]>();
        public List<string> Addresses = new List<string>();
        public string MessageId;
        public int Seq;
    }

    static object[] Row(Case c, long ms, string server, string ev, string source, string iid, string sender, string[] rcpts, string status, string client, string peer, string connector, string context, string related, string peerIp, string custom, long count)
    {
        var row = new object[23];
        row[0] = c.MessageId; row[1] = ms; row[2] = server; row[3] = ev; row[4] = source; row[5] = iid; row[6] = sender;
        row[7] = rcpts == null || rcpts.Length == 0 ? null : string.Join(";", rcpts); row[8] = status; row[9] = count; row[10] = 4096L; row[11] = "Subject"; row[12] = null;
        row[13] = client; row[14] = peer; row[15] = connector; row[16] = context; row[17] = "Incoming"; row[18] = related; row[19] = null; row[20] = peerIp; row[21] = null; row[22] = custom;
        return row;
    }

    static string[] Recipients(Random64 r, Case c, int max)
    {
        int n = 1 + r.Int(max);
        var list = new List<string>();
        for (int i = 0; i < n; i++)
        {
            string a = c.Addresses.Count > 0 && r.Chance(60) ? r.Pick(c.Addresses) : Address(r, r.Chance(8) ? 3 : r.Chance(15) ? 1 : r.Chance(20) ? 2 : 0);
            if (r.Chance(10)) a = a.ToUpperInvariant();
            list.Add(a);
            if (!c.Addresses.Contains(a)) c.Addresses.Add(a);
        }
        if (r.Chance(8) && list.Count > 0) list.Add(list[0]);
        return list.ToArray();
    }

    static string StatusFor(Random64 r, int n)
    {
        if (r.Chance(10)) return null;
        if (n > 1 && r.Chance(45))
        {
            var parts = new List<string>();
            for (int i = 0; i < n; i++) parts.Add(Pick(r, Statuses));
            return string.Join(";", parts.Select(p => p.Replace(";", ",")));
        }
        return Pick(r, Statuses);
    }

    static string Custom(Random64 r)
    {
        var segments = new List<string>();
        int n = 1 + r.Int(3);
        for (int i = 0; i < n; i++)
        {
            var parts = new List<string> { "ruleId=" + r.Int(0x7fffffff).ToString("x8", CultureInfo.InvariantCulture) + "-" + r.Int(9999).ToString("0000") + "-0000-0000-00000000" + r.Int(9999).ToString("0000") };
            if (!r.Chance(10)) parts.Add("action=" + Pick(r, new[] { "RejectMessage", "AppendDisclaimer", "ModerateMessageByUser", "SetHeader", "Reject <b>x</b>", "  ", "" }));
            if (!r.Chance(40)) parts.Add("mode=" + Pick(r, new[] { "Enforce", "AuditAndNotify", "enforce", "Audit" }));
            segments.Add(string.Join(";", parts));
        }
        return string.Join("|", segments);
    }

    // One piece of the life of a message: a few events that go together.
    static void Piece(Random64 r, Case c, ref long t, string server)
    {
        string iid = r.Chance(10) ? null : (1000 + r.Int(4)).ToString(CultureInfo.InvariantCulture);
        string sender = r.Chance(8) ? null : Address(r, r.Chance(50) ? 0 : 1);
        string peer = Pick(r, ServerHosts), client = Pick(r, Clients), connector = r.Chance(15) ? null : Pick(r, Connectors);
        string peerIp = r.Chance(30) ? Pick(r, new[] { "10.20.0.12", "203.0.113.9", "2001:db8::9", "1.2.3" }) : null;
        string ctx = r.Chance(40) ? Pick(r, Contexts) : null;
        string srv = server;
        long clock = t;
        int kind = r.Int(16);
        var rcpts = Recipients(r, c, r.Chance(1) ? 900 : r.Chance(15) ? 12 : 3);
        long gap() { return r.Chance(2) ? r.Int(3) * 86400000L + r.Int(90000000) : r.Chance(70) ? r.Int(2500) : r.Chance(80) ? r.Int(70000) : r.Int(8) * 3600000L + r.Int(1000000); }
        Action<string, string, string[], string, string, long> add = (ev, source, rc, status, related, dt) =>
        {
            clock += dt;
            c.Events.Add(Row(c, clock, srv, ev, source, iid, sender, rc, status, client, peer, connector, ctx, related, peerIp, ev == "AGENTINFO" ? Custom(r) : null, rc == null ? 0 : rc.Length));
        };
        switch (kind)
        {
            case 0: add("RECEIVE", "SMTP", rcpts, null, null, gap()); add("DELIVER", "STOREDRIVER", rcpts, StatusFor(r, rcpts.Length), null, gap()); break;
            case 1: add("SUBMIT", "STOREDRIVER", rcpts, r.Chance(30) ? "MDB:" + r.Int(99) : null, null, gap()); add("RECEIVE", "STOREDRIVER", rcpts, null, null, r.Int(1500)); add("SEND", "SMTP", rcpts, StatusFor(r, rcpts.Length), null, gap()); break;
            case 2: add("RECEIVE", "SMTP", rcpts, null, null, gap()); string list = "list" + r.Int(6) + "@contoso.com"; add("EXPAND", "ROUTING", rcpts, "250 2.1.5 RESOLVER.GRP.Expanded", list, gap());
                add("DROP", "ROUTING", new[] { list }, "250 2.1.5 RESOLVER.GRP.Expanded; list expanded", null, r.Int(30)); break;
            case 3: add("EXPAND", "ROUTING", r.Chance(50) ? null : rcpts, r.Chance(50) ? "250 2.1.5 RESOLVER.GRP.Expanded" : null, "list" + r.Int(6) + "@contoso.com", gap()); add("DROP", "ROUTING", new[] { "list" + r.Int(6) + "@contoso.com" }, "250 2.1.5 RESOLVER.GRP.Expanded", null, r.Int(30)); break;
            case 4: for (int i = 0, n = 1 + r.Int(5); i < n; i++) add("DEFER", Pick(r, new[] { "SMTP", "STOREDRIVER", "ROUTING" }), r.Chance(70) ? rcpts : Recipients(r, c, 3), r.Chance(70) ? Pick(r, Statuses) : StatusFor(r, rcpts.Length), null, r.Chance(60) ? r.Int(900000) : gap()); break;
            case 5: for (int i = 0, n = 1 + r.Int(4); i < n; i++) add(Pick(r, new[] { "SUBMITDEFER", "RESUBMITDEFER" }), "STOREDRIVER", rcpts, Pick(r, Statuses), null, gap()); break;
            case 6: add("FAIL", "SMTP", rcpts, StatusFor(r, rcpts.Length), null, gap()); break;
            case 7: add("DELIVERFAIL", "STOREDRIVER", rcpts, StatusFor(r, rcpts.Length), null, gap()); break;
            case 8: add("DROP", "AGENT", rcpts, StatusFor(r, rcpts.Length), null, gap()); break;
            case 9: add("AGENTINFO", "AGENT", null, null, null, gap()); break;
            case 10: add("SENDEXTERNAL", "SMTP", rcpts, StatusFor(r, rcpts.Length), null, gap()); if (r.Chance(50)) add("SENDEXTERNAL", "SMTP", Recipients(r, c, 2), StatusFor(r, 1), null, r.Int(900)); break;
            case 11: add("TRANSFER", "ROUTING", rcpts, r.Chance(50) ? string.Concat(Enumerable.Repeat(";", rcpts.Length)) : Pick(r, Statuses), null, gap()); add("TRANSFER", "ROUTING", rcpts, null, null, r.Int(900)); break;
            case 12: add("RESOLVE", "ROUTING", rcpts, null, r.Chance(80) ? Address(r, 0) : null, gap()); add("REDIRECT", "ROUTING", rcpts, null, r.Chance(80) ? Address(r, 1) : null, gap()); break;
            case 13: add("DSN", "DSN", rcpts, Pick(r, new[] { "Delay DSN generated", "Delivery DSN: relay success", "non-delivery report", null, "" }), null, gap()); break;
            case 14: add("DUPLICATEDELIVER", "STOREDRIVER", rcpts, null, null, gap()); add("POISONMESSAGE", "STOREDRIVER", rcpts, null, null, gap()); break;
            default: add(Pick(r, Events), Pick(r, SourceNames), r.Chance(80) ? rcpts : null, r.Chance(70) ? Pick(r, Statuses) : null, r.Chance(30) ? Address(r, 2) : null, gap()); break;
        }
        t = clock;
    }

    static void SmtpSessions(Random64 r, Case c)
    {
        int n = r.Chance(50) ? 0 : 1 + r.Int(3);
        for (int i = 0; i < n && c.Events.Count > 0; i++)
        {
            var e = r.Pick(c.Events);
            var s = new object[25];
            bool receive = r.Chance(70);
            s[0] = c.MessageId; s[1] = (long)e[1] + r.Int(400) - 200; s[2] = (long)s[1] + r.Int(2000); s[3] = e[2]; s[4] = receive ? "Receive" : "Send"; s[5] = r.Chance(70) ? Pick(r, new[] { "FrontEnd", "Edge", "Hub", "" }) : null;
            s[6] = r.Chance(70) ? Pick(r, Connectors) : null; s[7] = Pick(r, new[] { "198.51.100.10:50000", "[2001:db8::7]:25", null, "10.0.0.1" }); s[8] = "10.20.0.11:25"; s[9] = Pick(r, Clients); s[10] = r.Chance(50) ? "TLS 1.2" : null;
            s[11] = r.Chance(30) ? "Anonymous" : null; s[12] = Address(r, 0); s[13] = 1L; s[14] = Pick(r, new[] { "Accepted", "Deferred", "Rejected" });
            s[15] = r.Chance(70) ? "250 2.6.0 <" + c.MessageId + "> [InternalId=" + e[5] + ", Hostname=" + Pick(r, ServerHosts) + "] Queued mail for delivery" : null;
            s[17] = "SESSION" + r.Int(100000); s[23] = e[5]; s[24] = e[7];
            c.Sessions.Add(s);
        }
    }

    /// <summary>The case number n of a seed, as JSON.</summary>
    public static string Make(ulong seed, int n)
    {
        var r = new Random64(seed ^ ((ulong)n * 0xD6E8FEB86659FD93UL));
        var c = new Case { MessageId = "<m" + n + "@contoso.example>" };
        long t = Base + r.Int(7200000);
        int pieces = r.Chance(1) && n % 7 == 0 ? 700 + r.Int(1500) : 1 + r.Int(r.Chance(10) ? 14 : 5);
        string server = Pick(r, Servers);
        c.Events.Add(Row(c, t, server, r.Chance(60) ? "RECEIVE" : "SUBMIT", r.Chance(60) ? "SMTP" : "STOREDRIVER", "1000", Address(r, 0), Recipients(r, c, 3), null, Pick(r, Clients), Pick(r, ServerHosts), null, null, null, null, null, 1));
        for (int i = 0; i < pieces; i++) { if (r.Chance(35)) server = Pick(r, Servers); Piece(r, c, ref t, server); }
        c.Events.Sort((a, b) => ((long)a[1]).CompareTo((long)b[1]));
        SmtpSessions(r, c);
        using (var ms = new System.IO.MemoryStream())
        {
            using (var w = new Utf8JsonWriter(ms, new JsonWriterOptions { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }))
            {
                w.WriteStartObject();
                w.WriteString("id", c.MessageId);
                w.WritePropertyName("events"); WriteRows(w, c.Events);
                w.WritePropertyName("sessions"); WriteRows(w, c.Sessions);
                w.WritePropertyName("collected"); w.WriteStartArray();
                foreach (var s in Servers.Where(x => r.Chance(80))) w.WriteStringValue(s);
                if (r.Chance(30)) w.WriteStringValue("EXCH09.contoso.com");
                w.WriteEndArray();
                w.WriteBoolean("noRules", r.Chance(15));
                w.WritePropertyName("domains"); w.WriteStartArray(); w.WriteStringValue("contoso.com"); if (r.Chance(30)) w.WriteStringValue("fabrikam.example"); w.WriteEndArray();
                w.WritePropertyName("servers"); w.WriteStartArray(); foreach (var s in Servers.Take(1 + r.Int(3))) w.WriteStringValue(s); w.WriteEndArray();
                w.WritePropertyName("edge"); w.WriteStartArray(); if (r.Chance(40)) w.WriteStringValue("edge01.contoso.com"); if (r.Chance(10)) w.WriteStringValue("mx1.fabrikam.example"); w.WriteEndArray();
                if (r.Chance(40)) w.WriteString("ruleName", Pick(r, new[] { "Salary data stays internal", "Rule with a very long name that goes on and on and on and on and on and on and on and on and on and on", "<i>markup</i>", "" })); else w.WriteNull("ruleName");
                w.WritePropertyName("result"); w.WriteStartObject();
                int code = r.Chance(8) ? 0 : r.Int(Codes.Length);
                string codeName = Codes[code];
                w.WriteString("code", codeName);
                var family = new[] { "None", "Delivered", "SentToNextHop", "EndNotVisible", "Pending", "NotDelivered", "NotSentByDesign", "RefusedAtTheDoor", "NotARecipient" };
                w.WriteString("family", r.Chance(60) ? "None" : Pick(r, family));
                int marks = 0; foreach (var bit in MarkBits) if (r.Chance(12)) marks |= bit;
                w.WriteNumber("marks", marks);
                w.WriteNumber("sendings", 1 + r.Int(3));
                if (r.Chance(10)) w.WriteString("reportOf", "<orig" + r.Int(9) + "@contoso.example>"); else w.WriteNull("reportOf");
                if (r.Chance(10)) w.WriteString("reportedBy", "<report" + r.Int(9) + "@contoso.example>"); else w.WriteNull("reportedBy");
                w.WritePropertyName("sendingList"); w.WriteStartArray();
                int sends = r.Chance(30) ? 0 : 1 + r.Int(3);
                for (int i = 0; i < sends; i++)
                {
                    w.WriteStartObject();
                    w.WriteNumber("number", r.Chance(10) ? 0 : i + 1);
                    w.WriteNumber("start", (long)r.Pick(c.Events)[1] - (r.Chance(20) ? 500 : 0));
                    w.WritePropertyName("recipients"); w.WriteStartArray();
                    foreach (var a in c.Addresses.Where(x => r.Chance(60)))
                    {
                        w.WriteStartArray(); w.WriteStringValue(r.Chance(15) ? a.ToUpperInvariant() : a); w.WriteStringValue(r.Chance(15) ? "Unknown" : Pick(r, Codes)); w.WriteEndArray();
                    }
                    w.WriteEndArray();
                    w.WriteEndObject();
                }
                w.WriteEndArray();
                w.WriteEndObject();
                w.WriteEndObject();
            }
            return Encoding.UTF8.GetString(ms.ToArray());
        }
    }

    static void WriteRows(Utf8JsonWriter w, List<object[]> rows)
    {
        w.WriteStartArray();
        foreach (var row in rows)
        {
            w.WriteStartArray();
            foreach (var v in row) { if (v == null) w.WriteNullValue(); else if (v is long) w.WriteNumberValue((long)v); else if (v is int) w.WriteNumberValue((int)v); else w.WriteStringValue((string)v); }
            w.WriteEndArray();
        }
        w.WriteEndArray();
    }
}
