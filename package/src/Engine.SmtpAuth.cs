// =============================================================================
//  Exchange Log Report - engine, part 12: authenticated user of SMTP sessions
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The authenticated user of an SMTP transaction is the account that Exchange itself wrote in its protocol log
//  ("* data=<account> context=authenticated"), tied to a successful AUTH of the same session. It is never decoded from
//  the AUTH payload and never derived from MAIL FROM, HELO or the client address.
//
//  1. Parse   (many threads) the session is followed line by line: typed observations (AUTH attempt, result, identity,
//             XPROXY, STARTTLS, EHLO, MAIL) are cut in parts of at most 256 observations, 64 ranges of sequence numbers and
//             128 KiB and drained at once into a file-local spool together with the finished transactions; nothing grows with
//             the length of a connection. AUTH payloads, challenges and unknown mechanisms are removed before anything is stored.
//  2. Apply   (one thread, same transaction as the rows) the spool is written in pages; then every session touched by the
//             batch is replayed again from the evidence stored in the database: one scope at a time, in pages, one state
//             machine per connection epoch, and for a back-end session proxied by a front end the strict correlation with
//             the front-end interval that was effective at the XPROXY. The result does not depend on the order of the
//             files, nor on the collection that read them, and a later AUTH never changes what was proved earlier.
//  3. Report  the five values (mechanism, result, last attempt, user, evidence) are formatted by SmtpAuthView.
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
    internal enum IdKind { Invalid, User, Technical }

    /// <summary>Validated parameters of an XPROXY command (structure only: nothing else of the command is kept).</summary>
    internal sealed class XProxyInfo
    {
        public string Sid, Ip, Helo;
        public int Port;
        public bool Valid;
        public string Text { get { return "XPROXY SID=" + Sid + " IP=" + Ip + (Port > 0 ? " PORT=" + Port.ToString(CultureInfo.InvariantCulture) : "") + (Helo != null ? " DOMAIN=" + Helo : ""); } }
    }

    /// <summary>Kind of a client line. p payload of an AUTH exchange, c cancel (*), q QUIT, r RSET, A AUTH, X XPROXY, T STARTTLS, E EHLO/HELO, M MAIL, o other.</summary>
    internal struct SmtpCommand
    {
        public char Kind;
        public string Mech;
        public XProxyInfo Proxy;
        public bool Interrupted;
    }

    /// <summary>Grammar, identity rules and redaction shared by the parser, the resolver and the reports.</summary>
    internal static class SmtpAuth
    {
        public const string Redacted = "[redacted]";
        public const string TechnicalText = "[technical]", InvalidText = "[invalid]";
        // Results and last attempts.
        public const string NotAttempted = "Not attempted", InProgress = "In progress", Succeeded = "Succeeded", Failed = "Failed", Abandoned = "Abandoned", Unknown = "Unknown";
        // Evidence of the identity.
        public const string Direct = "Direct", FrontEndProxy = "FrontEndProxy", Missing = "Missing", NotApplicable = "NotApplicable", Ambiguous = "Ambiguous";

        static readonly Regex Base64Rx = new Regex(@"^[A-Za-z0-9+/=]*$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex OpaqueRx = new Regex(@"[A-Za-z0-9+/=]{24,}", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex OpaqueEventRx = new Regex(@"[A-Za-z0-9+/=]{16,}", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex ProxyRx = new Regex(@"^\s*Proxy session was successfully set up\.\s*Session for\s*(?<a>\S+)\s+will now be proxied\s*$", RegexOptions.Compiled | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex UpnRx = new Regex(@"^[^@\\\s]+@[^@\\\s]+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex DownLevelRx = new Regex(@"^[^@\\\s]+\\[^@\\\s]+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex SidRx = new Regex(@"^s-1-\d+(-\d+)+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex SimpleRx = new Regex(@"^[^@\\\s<>""/|:;,=*?\[\]]+$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex SessionIdRx = new Regex(@"^[0-9A-Za-z]{1,64}$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex HostRx = new Regex(@"^[A-Za-z0-9._\-]{1,255}$", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly HashSet<string> TechnicalSids = new HashSet<string>(StringComparer.Ordinal) { "s-1-5-7", "s-1-5-18", "s-1-5-19", "s-1-5-20", "s-1-1-0" };
        static readonly HashSet<string> NotAnAccount = new HashSet<string>(StringComparer.Ordinal) { "unrecognized", "unknown", "none", "null", "n/a" };
        static readonly HashSet<string> KnownVerbs = new HashSet<string>(StringComparer.Ordinal) {
            "EHLO", "HELO", "MAIL", "RCPT", "DATA", "BDAT", "RSET", "QUIT", "STARTTLS", "NOOP", "VRFY", "EXPN", "HELP", "AUTH", "XPROXY", "X-EXPS", "XEXCH50", "XSHADOW", "XQDISCARD", "XORAR", "X-ANONYMOUSTLS", "X-SHADOWREDUNDANCY" };

        // ---------------------------------------------------------------- identity

        /// <summary>
        /// Normalised account of an identity written by Exchange: UPN, DOMAIN\sam, SID or simple name, lower case, 512 characters at most, no
        /// control character. Machine and anonymous identities are technical, anything else (bracketed placeholders such as
        /// "[unrecognized]", empty values, phrases) is invalid.
        /// </summary>
        public static IdKind ParseIdentity(string raw, out string account)
        {
            account = null;
            if (raw == null) return IdKind.Invalid;
            string t = raw.Trim().Trim('"');
            if (t == TechnicalText) return IdKind.Technical;
            if (t.Length == 0 || t.Length > 512 || t[0] == '[') return IdKind.Invalid;
            foreach (char ch in t) if (ch < ' ' || ch == (char)0x7f) return IdKind.Invalid;
            string u = Identity.User(t);
            if (u == null || NotAnAccount.Contains(u)) return IdKind.Invalid;
            if (u == "anonymous" || u == "anonymous logon" || u.StartsWith("nt authority\\", StringComparison.Ordinal) || u.StartsWith("nt service\\", StringComparison.Ordinal)) return IdKind.Technical;
            if (SidRx.IsMatch(u))
            {
                if (TechnicalSids.Contains(u) || u.StartsWith("s-1-5-80-", StringComparison.Ordinal)) return IdKind.Technical;
                account = u;
                return IdKind.User;
            }
            if (!UpnRx.IsMatch(u) && !DownLevelRx.IsMatch(u) && !SimpleRx.IsMatch(u)) return IdKind.Invalid;
            if (Identity.Bare(u).EndsWith("$", StringComparison.Ordinal)) return IdKind.Technical;
            account = u;
            return IdKind.User;
        }

        static string IdentityText(IdKind kind, string account) { return kind == IdKind.User ? account : kind == IdKind.Technical ? TechnicalText : InvalidText; }

        // ---------------------------------------------------------------- mechanisms and commands

        static string FirstToken(string text)
        {
            if (string.IsNullOrEmpty(text)) return "";
            string t = text.TrimStart();
            int sp = t.IndexOf(' ');
            return sp < 0 ? t : t.Substring(0, sp);
        }

        static int Tokens(string text) { return string.IsNullOrWhiteSpace(text) ? 0 : text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries).Length; }

        /// <summary>Canonical mechanism of an AUTH or X-EXPS command; an unknown mechanism is never kept ("Unknown").</summary>
        public static string Mechanism(string args, bool exps)
        {
            string token = FirstToken(args).ToUpperInvariant();
            if (exps)
            {
                if (token == "EXCHANGEAUTH" || token == "GSSAPI" || token == "NTLM") return "X-EXPS " + token;
                return "Unknown";
            }
            if (token == "LOGIN" || token == "PLAIN" || token == "NTLM" || token == "GSSAPI" || token == "NEGOTIATE") return token;
            return "Unknown";
        }

        public static bool IsTechnicalMechanism(string mechanism) { return mechanism != null && mechanism.StartsWith("X-EXPS", StringComparison.Ordinal); }

        /// <summary>Structure of an XPROXY command: SID, IP, optional PORT and DOMAIN. Duplicated or malformed parameters invalidate it.</summary>
        public static XProxyInfo ParseXProxy(string args)
        {
            var x = new XProxyInfo();
            bool bad = false, haveSid = false, haveIp = false, havePort = false, haveDomain = false;
            if (args != null)
            {
                foreach (var part in args.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    int eq = part.IndexOf('=');
                    if (eq <= 0) continue;
                    string k = part.Substring(0, eq).ToUpperInvariant(), v = part.Substring(eq + 1);
                    if (k == "SID")
                    {
                        if (haveSid || !SessionIdRx.IsMatch(v)) bad = true; else { x.Sid = v; haveSid = true; }
                    }
                    else if (k == "IP")
                    {
                        IPAddress ip;
                        if (haveIp || !IPAddress.TryParse(v, out ip) || v.IndexOf('%') >= 0) bad = true; else { x.Ip = Canonical(ip); haveIp = true; }
                    }
                    else if (k == "PORT")
                    {
                        int p;
                        if (havePort || !int.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out p) || p < 1 || p > 65535) bad = true; else { x.Port = p; havePort = true; }
                    }
                    else if (k == "DOMAIN")
                    {
                        if (haveDomain || !HostRx.IsMatch(v)) bad = true; else { x.Helo = v; haveDomain = true; }
                    }
                }
            }
            x.Valid = !bad && haveSid && haveIp;
            return x;
        }

        public static string Canonical(IPAddress ip) { return (ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip).ToString(); }

        public static bool SameIp(string endpointA, string endpointB)
        {
            IPAddress a, b;
            if (string.IsNullOrEmpty(endpointA) || string.IsNullOrEmpty(endpointB)) return false;
            if (!IPAddress.TryParse(Identity.Host(endpointA), out a) || !IPAddress.TryParse(Identity.Host(endpointB), out b)) return false;
            return Canonical(a) == Canonical(b);
        }

        public static bool SameIpText(string ip, string endpoint)
        {
            IPAddress a, b;
            if (string.IsNullOrEmpty(ip) || string.IsNullOrEmpty(endpoint)) return false;
            if (!IPAddress.TryParse(ip, out a) || !IPAddress.TryParse(Identity.Host(endpoint), out b)) return false;
            return Canonical(a) == Canonical(b);
        }

        public static int Port(string endpoint)
        {
            if (string.IsNullOrEmpty(endpoint)) return 0;
            string s = endpoint.Trim();
            if (s.StartsWith("[", StringComparison.Ordinal))
            {
                int close = s.IndexOf(']');
                if (close < 0 || close + 1 >= s.Length || s[close + 1] != ':') return 0;
                s = s.Substring(close + 2);
            }
            else
            {
                int colon = s.LastIndexOf(':');
                if (colon < 0 || s.IndexOf(':') != colon) return 0;
                s = s.Substring(colon + 1);
            }
            int p;
            return int.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out p) && p > 0 && p <= 65535 ? p : 0;
        }

        public static bool TryEndpointAddress(string endpoint, out IPAddress address)
        {
            address = null;
            return Port(endpoint) > 0 && IPAddress.TryParse(Identity.Host(endpoint), out address);
        }

        public static int Code(string data)
        {
            if (data == null || data.Length < 3) return 0;
            int v = 0;
            for (int i = 0; i < 3; i++) { int d = data[i] - '0'; if (d < 0 || d > 9) return 0; v = v * 10 + d; }
            return data.Length == 3 || data[3] == ' ' || data[3] == '-' ? v : 0;
        }

        public static bool IsAuthCode(int code)
        {
            return code == 235 || code == 454 || code == 501 || code == 503 || code == 504 || code == 530 || code == 534 || code == 535 || code == 538;
        }

        public static bool AlreadyAuthenticated(int code, string data)
        {
            return code == 503 && data != null && data.IndexOf("already authenticated", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        /// <summary>
        /// Classifies a client line and returns the text that may be stored. During an AUTH exchange every line made only of base64
        /// characters is a payload (a user name, a password, a token): it is removed. "*", QUIT and RSET end the exchange; any other
        /// line is a command and ends it too.
        /// </summary>
        public static SmtpCommand Command(string data, ref bool inAuth, out string clean)
        {
            clean = data ?? "";
            var cmd = new SmtpCommand { Kind = 'o' };
            string t = clean.Trim();
            if (inAuth)
            {
                string up = t.ToUpperInvariant();
                if (t == "*") { inAuth = false; cmd.Kind = 'c'; return cmd; }
                if (up == "QUIT") { inAuth = false; cmd.Kind = 'q'; return cmd; }
                if (up == "RSET") { inAuth = false; cmd.Kind = 'r'; return cmd; }
                if (t.Length == 0) { cmd.Kind = 'p'; return cmd; }
                if (Base64Rx.IsMatch(t)) { clean = Redacted; cmd.Kind = 'p'; return cmd; }
                inAuth = false;
                cmd.Interrupted = true;
            }
            int sp = t.IndexOf(' ');
            string verb = (sp < 0 ? t : t.Substring(0, sp)).ToUpperInvariant();
            string rest = sp < 0 ? "" : t.Substring(sp + 1).Trim();
            switch (verb)
            {
                case "AUTH":
                case "X-EXPS":
                    cmd.Kind = 'A';
                    cmd.Mech = Mechanism(rest, verb == "X-EXPS");
                    inAuth = true;
                    clean = verb + " " + (cmd.Mech == "Unknown" ? "[unknown]" : verb == "X-EXPS" ? cmd.Mech.Substring(7) : cmd.Mech) + (Tokens(rest) > 1 ? " " + Redacted : "");
                    return cmd;
                case "XPROXY":
                    cmd.Kind = 'X';
                    cmd.Proxy = ParseXProxy(rest);
                    clean = cmd.Proxy.Valid ? cmd.Proxy.Text : "XPROXY [invalid]";
                    return cmd;
                case "EHLO":
                case "HELO":
                    cmd.Kind = 'E';
                    cmd.Mech = HostRx.IsMatch(rest) ? rest : null;
                    return cmd;
                case "STARTTLS": cmd.Kind = 'T'; return cmd;
                case "MAIL": cmd.Kind = 'M'; return cmd;
                case "QUIT": cmd.Kind = 'q'; return cmd;
                case "RSET": cmd.Kind = 'r'; return cmd;
            }
            if (!KnownVerbs.Contains(verb) && t.Length >= 8 && Base64Rx.IsMatch(t)) { clean = Redacted; cmd.Kind = 'p'; }
            return cmd;
        }

        /// <summary>Text that may be stored for a server response; updates the AUTH exchange state (334 opens or continues it, 235 or a final reply closes it).</summary>
        public static string CleanResponse(string data, ref bool inAuth)
        {
            data = data ?? "";
            int code = Code(data);
            bool continuation = data.Length > 3 && data[3] == '-';
            if (code == 334) { inAuth = true; return "334 " + Redacted; }
            if (code == 235) { inAuth = false; return "235 2.7.0 Authentication successful"; }
            if (inAuth)
            {
                string clean = data;
                if (OpaqueRx.IsMatch(data)) clean = code > 0 ? code.ToString(CultureInfo.InvariantCulture) + (continuation ? "-" : " ") + Redacted : Redacted;
                if (code > 0 && !continuation) inAuth = false;
                return clean;
            }
            return data;
        }

        /// <summary>
        /// Classifies a "*" event of the protocol log: 1 identity written by Exchange ("data=<account> context=authenticated"),
        /// 2 proxy set-up ("Proxy session was successfully set up. Session for <account> will now be proxied"), 0 anything else.
        /// Returns the text that may be stored. During an AUTH exchange an event with an opaque token is removed.
        /// </summary>
        public static int ClassifyEvent(string data, string ctx, bool inAuth, out string cleanData, out string cleanCtx, out IdKind kind, out string account)
        {
            cleanData = data ?? ""; cleanCtx = ctx ?? ""; kind = IdKind.Invalid; account = null;
            if (!string.IsNullOrEmpty(data) && string.Equals((ctx ?? "").Trim(), "authenticated", StringComparison.OrdinalIgnoreCase))
            {
                kind = ParseIdentity(data, out account);
                cleanData = IdentityText(kind, account);
                cleanCtx = "authenticated";
                return 1;
            }
            Match m;
            bool inContext = !string.IsNullOrEmpty(ctx);
            m = ProxyRx.Match(inContext ? ctx : data ?? "");
            if (m.Success)
            {
                kind = ParseIdentity(m.Groups["a"].Value, out account);
                string phrase = "Proxy session was successfully set up. Session for " + IdentityText(kind, account) + " will now be proxied";
                if (inContext) cleanCtx = phrase; else cleanData = phrase;
                return 2;
            }
            if (inAuth && ((!string.IsNullOrEmpty(data) && OpaqueEventRx.IsMatch(data)) || (!string.IsNullOrEmpty(ctx) && OpaqueEventRx.IsMatch(ctx))))
            {
                cleanData = string.IsNullOrEmpty(data) ? "" : Redacted;
                cleanCtx = string.IsNullOrEmpty(ctx) ? "" : Redacted;
            }
            return 0;
        }

        // ---------------------------------------------------------------- redaction of stored transcripts

        /// <summary>
        /// Removes what must never be shown from a stored SMTP transcript: AUTH payloads and challenges, the text of an authentication
        /// success, the mechanism arguments and the parameters of XPROXY other than SID, IP, PORT and DOMAIN. Applying it twice gives
        /// the same text (transcripts written before the redaction was done at collection).
        /// </summary>
        public static string RedactTranscript(string text)
        {
            if (string.IsNullOrEmpty(text)) return text;
            if (text.IndexOf("AUTH", StringComparison.OrdinalIgnoreCase) < 0 && text.IndexOf("X-EXPS", StringComparison.OrdinalIgnoreCase) < 0 && text.IndexOf("334", StringComparison.Ordinal) < 0
                && text.IndexOf("235", StringComparison.Ordinal) < 0 && text.IndexOf("XPROXY", StringComparison.OrdinalIgnoreCase) < 0 && text.IndexOf("Proxy session", StringComparison.OrdinalIgnoreCase) < 0)
                return text;
            var sb = new StringBuilder(text.Length);
            bool inAuth = false;
            int pos = 0;
            while (pos < text.Length)
            {
                int end = text.IndexOf('\n', pos);
                bool last = end < 0;
                string line = last ? text.Substring(pos) : text.Substring(pos, end - pos);
                sb.Append(RedactLine(line, ref inAuth));
                if (!last) sb.Append('\n');
                pos = last ? text.Length : end + 1;
            }
            return sb.ToString();
        }

        static string RedactLine(string line, ref bool inAuth)
        {
            // "HH:mm:ss.fff TAG DATA  [CONTEXT]"
            if (line.Length < 15 || line[2] != ':' || line[5] != ':' || line[8] != '.' || line[12] != ' ') return line;
            int tagEnd = line.IndexOf(' ', 13);
            string tag = tagEnd < 0 ? line.Substring(13) : line.Substring(13, tagEnd - 13);
            string rest = tagEnd < 0 ? "" : line.Substring(tagEnd + 1);
            string data = rest, ctx = "";
            if (rest.EndsWith("]", StringComparison.Ordinal))
            {
                int open = rest.LastIndexOf("  [", StringComparison.Ordinal);
                if (open >= 0) { data = rest.Substring(0, open); ctx = rest.Substring(open + 3, rest.Length - open - 4); }
            }
            string cd = data, cc = ctx;
            if (tag == "C:") { string clean; SmtpCommand cmd = Command(data, ref inAuth, out clean); cd = clean; }
            else if (tag == "S:") cd = CleanResponse(data, ref inAuth);
            else if (tag == "*") { IdKind k; string a; ClassifyEvent(data, ctx, inAuth, out cd, out cc, out k, out a); }
            else return line;
            if (cd == data && cc == ctx) return line;
            return line.Substring(0, 13) + tag + " " + cd + (cc.Length > 0 ? "  [" + cc + "]" : "");
        }
    }

    /// <summary>Presentation of the authentication values of a transaction (HTML, CSV and message routes).</summary>
    internal static class SmtpAuthView
    {
        public const string NotAvailable = "Not available";
        public const string Columns = "auth_mechanism, auth_result, auth_attempt_result, auth_user, auth_source";
        public static readonly string[] Names = { "Authentication mechanism", "Authentication result", "Last AUTH attempt", "Authenticated user", "Identity evidence" };
        // Written by a development build that stopped collecting evidence at a size limit; it is never a result any more: shown as Missing.
        const string RetiredSource = "Overflow";

        static string Text(object v) { return v == null || v is DBNull ? null : Convert.ToString(v, CultureInfo.InvariantCulture); }

        static bool Retired(object source) { return Text(source) == RetiredSource; }

        public static string Mechanism(object mechanism, object source)
        {
            if (Retired(source)) return NotAvailable;
            string m = Text(mechanism);
            if (m != null) return m;
            return Text(source) == SmtpAuth.NotApplicable ? "None" : NotAvailable;
        }

        public static string Result(object v) { return Text(v) ?? SmtpAuth.Unknown; }
        public static string Attempt(object v) { return Text(v) ?? SmtpAuth.Unknown; }
        public static string User(object v) { return Text(v) ?? NotAvailable; }

        public static string Evidence(object source)
        {
            switch (Text(source))
            {
                case SmtpAuth.Direct: return "Direct server log";
                case SmtpAuth.FrontEndProxy: return "Front end proxy";
                case SmtpAuth.Missing: return "Missing";
                case RetiredSource: return "Missing";
                case SmtpAuth.NotApplicable: return "Not applicable";
                case SmtpAuth.Ambiguous: return "Ambiguous";
                default: return "Legacy";
            }
        }

        /// <summary>The five display values of the columns auth_mechanism, auth_result, auth_attempt_result, auth_user, auth_source read at the offset of a row.</summary>
        public static string[] Fields(object[] row, int offset)
        {
            if (Retired(row[offset + 4])) return new[] { NotAvailable, SmtpAuth.Unknown, SmtpAuth.Unknown, NotAvailable, "Missing" };
            return new[] { Mechanism(row[offset], row[offset + 4]), Result(row[offset + 1]), Attempt(row[offset + 2]), User(row[offset + 3]), Evidence(row[offset + 4]) };
        }
    }

    /// <summary>
    /// Distinct authenticated users of each SMTP client for the report: kept in the private scratch database (never in memory, a shared
    /// relay can have thousands of accounts) and read one client at a time. Accounts are compared as the report compares identifiers.
    /// </summary>
    internal sealed class SmtpAuthAccounts : IDisposable
    {
        readonly ReportScratch _scratch;
        readonly string _table;
        readonly SqliteCommand _insert, _list;
        long _lastClient = -1;
        string _lastAccount;

        public SmtpAuthAccounts(ReportScratch scratch)
        {
            _scratch = scratch;
            _table = "a" + scratch.NewId();
            using (var c = scratch.Command("CREATE TABLE " + _table + "(client INTEGER NOT NULL, account TEXT NOT NULL COLLATE EXL_REPORT_ID, PRIMARY KEY(client, account)) WITHOUT ROWID;"))
                c.ExecuteNonQuery();
            _insert = scratch.Own(scratch.Command("INSERT OR IGNORE INTO " + _table + "(client,account) VALUES(@c,@a);"));
            _insert.Parameters.Add("@c", SqliteType.Integer); _insert.Parameters.Add("@a", SqliteType.Text);
            _insert.Prepare();
            _list = scratch.Own(scratch.Command("SELECT account FROM " + _table + " WHERE client=@c ORDER BY account;"));
            _list.Parameters.Add("@c", SqliteType.Integer);
            _list.Prepare();
        }

        public void Add(long client, string account)
        {
            if (client == _lastClient && string.Equals(account, _lastAccount, StringComparison.OrdinalIgnoreCase)) return;
            _insert.Parameters["@c"].Value = client; _insert.Parameters["@a"].Value = account;
            _insert.ExecuteNonQuery();
            _lastClient = client; _lastAccount = account;
        }

        /// <summary>Complete list of the accounts of a client, or the display text when there is none.</summary>
        public string List(long client)
        {
            var names = new List<string>();
            _list.Parameters["@c"].Value = client;
            using (var r = _list.ExecuteReader())
                while (r.Read()) names.Add(r.GetString(0));
            return names.Count == 0 ? SmtpAuthView.NotAvailable : string.Join(", ", names);
        }

        public void Dispose()
        {
            _insert.Dispose(); _list.Dispose();
            _scratch.Forget(_insert); _scratch.Forget(_list);
            using (var c = _scratch.Command("DROP TABLE " + _table + ";")) c.ExecuteNonQuery();
        }
    }

    /// <summary>A bounded piece of the evidence of one session, as written in smtp_auth_fragment. Part is the logical number in the session.</summary>
    internal sealed class AuthFragment
    {
        public const int CurrentFormat = 2;
        public string Server, Direction, Role, Connector, SessionId, LocalEp, RemoteEp, Helo, SourceKey, Coverage, ProxySid, ProxyIp, ProxyHelo, Observations;
        public long FirstOffset, FirstMs, LastMs, FirstSeq = -1, LastSeq = -1, ProxyPort, OriginMs;
        public long Part;
        public int Format = CurrentFormat;
        public bool CompleteStart, CompleteEnd, HasMail;

        /// <summary>The number of the part in the database: format 2 stores -1-part, so that it never meets a part of the first format.</summary>
        public long StoredPart { get { return Format >= 2 ? -1L - Part : Part; } }
    }

    /// <summary>The place of a MAIL in the evidence: the part that really holds it and its position (sequence number, or -(offset+2) without sequence numbers).</summary>
    internal struct MailRef
    {
        public bool Valid;
        public long Part;
        public long Position;
    }
}
