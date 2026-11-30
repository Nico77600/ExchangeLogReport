// =============================================================================
//  Exchange Log Report - engine, identity of a client device
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  A device is what an account connects with: a phone (ActiveSync device ID), an Outlook installation, a browser, an application. DeviceRules
//  gives each connection one stable identity, computed the same way for the report, its CSV files and the portal:
//
//    ActiveSync   the account and the device ID. The address does not count: a phone that changes network stays one device.
//    Outlook      the account, the client address, Windows or Mac and the major version. Mapi, Ews, Autodiscover, Oab and RpcHttp traffic of one
//                 computer is one device; two computers of one build behind two addresses are two devices, and a computer that changes address
//                 appears as two.
//    Browser      the account, the address and the browser family.
//    Application  the account, the address and the product named by the user agent (the protocol when there is none).
//
//  Nothing is compared with case, and an identity never crosses accounts. The label says no more than the evidence: the card says how the
//  device was identified.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace ExchangeLogReport
{
    public sealed class DeviceIdentity
    {
        public string Key;          // stable, lower case invariant: "eas|<user>|<device id>", "outlook|<user>|<address>|<family>|<major>", "browser|<user>|<address>|<browser family>", "app|<user>|<address>|<user agent or protocol>"
        public string Id;           // first 12 hexadecimal characters of SHA-256(Key): the value of URLs, filters and data attributes
        public string Kind;         // "ActiveSync", "Outlook", "Browser", "Application"
        public string Label;        // never claims more than the evidence
        public string IdentifiedBy; // "ActiveSync device ID", "address + Outlook build", "address + user agent"
        public string Family, Version;
    }

    internal static class DeviceRules
    {
        internal const string KindActiveSync = "ActiveSync", KindOutlook = "Outlook", KindBrowser = "Browser", KindApplication = "Application";

        static readonly RegexOptions Options = RegexOptions.CultureInvariant | RegexOptions.IgnoreCase;
        static readonly TimeSpan Limit = TimeSpan.FromMilliseconds(250);
        static readonly Regex OutlookNumber = new Regex(@"(?:Microsoft Outlook|MacOutlook|Outlook-Mac|Outlook)[ /](\d{1,3})\.(\d{1,3})(?:\.(\d{1,6}))?(?:\.(\d{1,6}))?", Options, Limit);
        static readonly Regex OfficeNumber = new Regex(@"Microsoft Office/(\d{1,3})\.(\d{1,3})", Options, Limit);
        static readonly Regex MsOfficeNumber = new Regex(@"MSOffice (\d{1,3})", Options, Limit);
        static readonly Regex AnyNumber = new Regex(@"(\d{1,3})\.(\d{1,3})(?:\.(\d{1,6}))?(?:\.(\d{1,6}))?", Options, Limit);
        static readonly Regex InternetExplorerNumber = new Regex(@"(?:MSIE |rv:)(\d{1,3})", Options, Limit);

        // Identities of the connections met recently: one connection is read many times (every session of an account repeats its values). Bounded.
        const int MemoLimit = 50000;
        // The identities added since the memo was last emptied.
        static int _memoAdded;
        static readonly System.Collections.Concurrent.ConcurrentDictionary<(string, string, string, string, string, string, string), DeviceIdentity> Memo = new System.Collections.Concurrent.ConcurrentDictionary<(string, string, string, string, string, string, string), DeviceIdentity>();

        /// <summary>The identity of one connection: the values of a log line, or of a stored session or client row (every value may be null or empty).</summary>
        internal static DeviceIdentity Compute(string user, string protocol, string clientIp, string userAgent, string deviceId, string deviceType, string software)
        {
            var memoKey = (user, protocol, clientIp, userAgent, deviceId, deviceType, software);
            DeviceIdentity known;
            if (Memo.TryGetValue(memoKey, out known)) return known;
            var identity = ComputeCore(user, protocol, clientIp, userAgent, deviceId, deviceType, software);
            if (Interlocked.Increment(ref _memoAdded) > MemoLimit) { Memo.Clear(); Volatile.Write(ref _memoAdded, 1); }
            Memo[memoKey] = identity;
            return identity;
        }

        static DeviceIdentity ComputeCore(string user, string protocol, string clientIp, string userAgent, string deviceId, string deviceType, string software)
        {
            string account = Clean(user, 200).ToLowerInvariant(), proto = Clean(protocol, 40), ip = Clean(clientIp, 64), agent = Clean(userAgent, 400),
                device = Clean(deviceId, 100), type = Clean(deviceType, 60), build = Clean(software, 100);
            if (device.Length > 0) return ActiveSync(account, ip, agent, device, type);
            string low = agent.ToLowerInvariant();
            var outlook = OutlookOf(agent, low, proto, build);
            if (outlook != null) return Outlook(account, ip, outlook);
            var browser = BrowserOf(agent, low, proto);
            if (browser != null) return Browser(account, ip, browser);
            return Application(account, proto, ip, agent, type);
        }

        static DeviceIdentity ActiveSync(string account, string ip, string agent, string device, string type)
        {
            string key = "eas|" + Part(account) + "|" + Part(device).ToLowerInvariant();
            string version;
            string model = ModelOf(agent, out version);
            string tail = device.Length > 4 ? device.Substring(device.Length - 4) : device;
            string name = type.Length > 0 ? type : "ActiveSync device";
            string label = model.Length > 0 && !string.Equals(model, name, StringComparison.OrdinalIgnoreCase) ? name + " - " + model + " ..." + tail.ToUpperInvariant() : name + " ..." + tail.ToUpperInvariant();
            return Make(key, KindActiveSync, label, "ActiveSync device ID", type.Length > 0 ? type : "ActiveSync", version);
        }

        sealed class OutlookInfo { public bool Mac; public int KeyMajor, Major = -1, Minor = -1; public string Version = ""; }

        static OutlookInfo OutlookOf(string agent, string low, string protocol, string software)
        {
            if (low.Contains("outlook-ios") || low.Contains("outlook-android") || low.Contains("outlookmobile")) return null;
            bool mac = low.Contains("macoutlook") || low.Contains("outlook-mac") || ((low.Contains("macintosh") || low.Contains("mac os x")) && (low.Contains("outlook") || low.Contains("microsoft office")));
            bool known = mac || low.Contains("microsoft outlook") || low.Contains("microsoft office") || low.Contains("outlook/") || low.StartsWith("outlook", StringComparison.Ordinal) ||
                low.Contains("ms-office") || low.Contains("msoffice") || low.Contains("msrpc") ||
                (agent.Length == 0 && (Is(protocol, "Mapi") || Is(protocol, "RpcHttp")));
            if (!known) return null;
            var info = new OutlookInfo { Mac = mac };
            Match m = Find(OutlookNumber, agent) ?? Find(OfficeNumber, agent);
            if (m != null) { Number(m, info); info.KeyMajor = info.Major; }
            else if ((m = Find(MsOfficeNumber, agent)) != null) { info.Major = info.KeyMajor = ToInt(m.Groups[1].Value); info.Version = m.Groups[1].Value; }
            // The key holds the major version of the user agent only, so that every log of the same computer gives the same key; the build the
            // back end logged completes what the card shows.
            else if (software.Length > 0 && (m = Find(AnyNumber, software)) != null) Number(m, info);
            return info;
        }

        static void Number(Match m, OutlookInfo info)
        {
            info.Major = ToInt(m.Groups[1].Value);
            info.Minor = ToInt(m.Groups[2].Value);
            var parts = new List<string> { m.Groups[1].Value, m.Groups[2].Value };
            if (m.Groups[3].Success) parts.Add(m.Groups[3].Value);
            if (m.Groups[4].Success) parts.Add(m.Groups[4].Value);
            info.Version = string.Join(".", parts);
        }

        static DeviceIdentity Outlook(string account, string ip, OutlookInfo info)
        {
            string key = "outlook|" + Part(account) + "|" + Part(ip).ToLowerInvariant() + "|" + (info.Mac ? "mac" : "windows") + "|" + info.KeyMajor.ToString(System.Globalization.CultureInfo.InvariantCulture);
            string product = info.Major < 0 ? "Outlook" : info.Mac ? "Outlook " + info.Major.ToString(System.Globalization.CultureInfo.InvariantCulture) : "Outlook " + OutlookRelease(info.Major, info.Minor);
            string label = (info.Mac ? "Mac - " : "Windows PC - ") + product + (ip.Length > 0 ? " - " + ip : "");
            return Make(key, KindOutlook, label, "address + Outlook build", info.Mac ? "Outlook for Mac" : "Outlook (Windows)", info.Version);
        }

        /// <summary>Outlook 2007, 2010 and 2013 each have a version of their own; 16.0 covers every later release, so it is shown as it is.</summary>
        static string OutlookRelease(int major, int minor)
        {
            string number = major.ToString(System.Globalization.CultureInfo.InvariantCulture);
            if (minor == 0 || minor < 0)
            {
                if (major == 12) return "2007";
                if (major == 14) return "2010";
                if (major == 15) return "2013";
            }
            return minor >= 0 ? number + "." + minor.ToString(System.Globalization.CultureInfo.InvariantCulture) : number;
        }

        sealed class BrowserInfo { public string Family = "", Version = ""; }

        static BrowserInfo BrowserOf(string agent, string low, string protocol)
        {
            bool owa = Is(protocol, "Owa") || Is(protocol, "Ecp");
            if (!owa && !low.StartsWith("mozilla/", StringComparison.Ordinal)) return null;
            var info = new BrowserInfo();
            Func<string, string> after = marker =>
            {
                int at = low.IndexOf(marker, StringComparison.Ordinal);
                if (at < 0) return null;
                int start = at + marker.Length, end = start;
                while (end < low.Length && end - start < 6 && char.IsDigit(low[end])) end++;
                return end > start ? low.Substring(start, end - start) : "";
            };
            string v;
            if ((v = after("edg/")) != null || (v = after("edge/")) != null || (v = after("edga/")) != null || (v = after("edgios/")) != null) { info.Family = "Edge"; info.Version = v; }
            else if ((v = after("opr/")) != null) { info.Family = "Opera"; info.Version = v; }
            else if ((v = after("firefox/")) != null || (v = after("fxios/")) != null) { info.Family = "Firefox"; info.Version = v; }
            else if ((v = after("chrome/")) != null || (v = after("crios/")) != null) { info.Family = "Chrome"; info.Version = v; }
            else if (low.Contains("safari/") && (v = after("version/")) != null) { info.Family = "Safari"; info.Version = v; }
            else if (low.Contains("msie ") || low.Contains("trident/"))
            {
                info.Family = "Internet Explorer";
                var m = Find(InternetExplorerNumber, agent);
                if (m != null) info.Version = m.Groups[1].Value;
            }
            else if (!owa) return null;
            return info;
        }

        static DeviceIdentity Browser(string account, string ip, BrowserInfo info)
        {
            string family = info.Family.Length > 0 ? info.Family : "Browser";
            string key = "browser|" + Part(account) + "|" + Part(ip).ToLowerInvariant() + "|" + Part(family).ToLowerInvariant();
            string label = "Browser" + (info.Family.Length > 0 ? " - " + info.Family : "") + (ip.Length > 0 ? " - " + ip : "");
            return Make(key, KindBrowser, label, "address + user agent", family, info.Version);
        }

        static DeviceIdentity Application(string account, string protocol, string ip, string agent, string type)
        {
            string product = ProductOf(agent);
            string family = ReportBuilder.ClientFamily(protocol, agent, type);
            string key = "app|" + Part(account) + "|" + Part(ip).ToLowerInvariant() + "|" + Part(product.Length > 0 ? product : protocol).ToLowerInvariant();
            string head = family.Length == 0 || string.Equals(family, "Unknown", StringComparison.OrdinalIgnoreCase) ? (product.Length > 0 ? product : protocol) :
                product.Length > 0 && !string.Equals(product, family, StringComparison.OrdinalIgnoreCase) ? family + " - " + product : family;
            string label = (head.Length > 0 ? head : "Application") + (ip.Length > 0 ? " - " + ip : "");
            string version = "";
            int slash = agent.IndexOf('/');
            if (slash >= 0 && product.Length > 0) version = Cut(agent.Substring(slash + 1), 40);
            return Make(key, KindApplication, label, "address + user agent", family, version);
        }

        /// <summary>The model a phone names in its user agent ("Apple-iPhone15C2/2107.102" gives iPhone15C2, "Android-SAMSUNG-SM-A515F/101.10" gives SM-A515F) and the version after the slash.</summary>
        static string ModelOf(string agent, out string version)
        {
            version = "";
            if (agent.Length == 0) return "";
            int slash = agent.IndexOf('/');
            string product = (slash >= 0 ? agent.Substring(0, slash) : agent).Trim();
            if (slash >= 0) version = Cut(agent.Substring(slash + 1), 40);
            if (product.StartsWith("Apple-", StringComparison.OrdinalIgnoreCase)) product = product.Substring(6);
            else if (product.StartsWith("Android-", StringComparison.OrdinalIgnoreCase))
            {
                product = product.Substring(8);
                int dash = product.IndexOf('-');
                if (dash > 0 && dash < product.Length - 1) product = product.Substring(dash + 1);
            }
            else if (product.Equals("Android", StringComparison.OrdinalIgnoreCase) || product.Equals("Apple", StringComparison.OrdinalIgnoreCase)) return "";
            return product.Length > 40 || product.IndexOf(' ') >= 0 ? "" : product;
        }

        static string ProductOf(string agent)
        {
            if (agent.Length == 0) return "";
            int end = 0;
            while (end < agent.Length && end < 40 && agent[end] != '/' && agent[end] != ' ' && agent[end] != '(' && agent[end] != ';') end++;
            return agent.Substring(0, end).Trim();
        }

        static DeviceIdentity Make(string key, string kind, string label, string identifiedBy, string family, string version)
        {
            return new DeviceIdentity { Key = key, Id = IdOf(key), Kind = kind, Label = label, IdentifiedBy = identifiedBy, Family = family ?? "", Version = version ?? "" };
        }

        static bool Is(string value, string expected) { return string.Equals(value, expected, StringComparison.OrdinalIgnoreCase); }

        static Match Find(Regex pattern, string text)
        {
            try { var m = pattern.Match(text); return m.Success ? m : null; }
            catch (RegexMatchTimeoutException) { return null; }
        }

        static int ToInt(string digits) { int n; return int.TryParse(digits, System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out n) ? n : 0; }

        static string Cut(string text, int max)
        {
            int end = 0;
            while (end < text.Length && end < max && text[end] != ' ' && text[end] != '(' && text[end] != ';') end++;
            return text.Substring(0, end);
        }

        /// <summary>A value of a log: the control characters are dropped (a user agent is attacker-controlled), the length is bounded, the ends are trimmed.</summary>
        static string Clean(string value, int max)
        {
            if (string.IsNullOrEmpty(value)) return "";
            if (value.Length <= max && !char.IsWhiteSpace(value[0]) && !char.IsWhiteSpace(value[value.Length - 1]))
            {
                int at = 0;
                while (at < value.Length && value[at] >= ' ' && value[at] != '\u007f') at++;
                if (at == value.Length) return value;
            }
            var sb = new StringBuilder(Math.Min(value.Length, max));
            foreach (char c in value)
            {
                if (sb.Length >= max) break;
                if (c >= ' ' && c != '\u007f') sb.Append(c);
            }
            return sb.ToString().Trim();
        }

        /// <summary>A part of a key: the separator of the key cannot appear in it.</summary>
        static string Part(string value) { return value.Replace('|', '/'); }

        /// <summary>The first 12 hexadecimal characters (lower case) of the SHA-256 of a key.</summary>
        internal static string IdOf(string key)
        {
            byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(key ?? ""));
            return Convert.ToHexString(hash, 0, 6).ToLowerInvariant();
        }

        /// <summary>The letter of a device inside one account and one report: 0 is A, 25 is Z, 26 is AA, 27 is AB. rank is the order by decreasing activity.</summary>
        internal static string Letter(int rank)
        {
            if (rank < 0) throw new ArgumentOutOfRangeException("rank", "The rank of a device is not negative.");
            var letters = new StringBuilder();
            for (int n = rank + 1; n > 0; n = (n - 1) / 26) letters.Insert(0, (char)('A' + (n - 1) % 26));
            return letters.ToString();
        }
    }
}
