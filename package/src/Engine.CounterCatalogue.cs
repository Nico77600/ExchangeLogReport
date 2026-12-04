// =============================================================================
//  Exchange Log Report - engine, the performance counters of an Exchange server: the list, its thresholds and the language table
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The one place that says which performance counters the tool reads, what each one may hold and where Microsoft publishes a limit for it. The
//  collection of the counters (Engine.CollectCounters.cs), the commands that create the collector set on a server and the Health view all read this list;
//  none of them has a list of its own. A column of a counter file that is not in the list is never read, stored or logged.
//
//    CounterCatalogue    the counters: the number stored in the tables (never renumbered once written), the object and the counter as Windows writes them,
//                        the roles that have them, the rule of the instances that are kept (fixed names or a pattern in code, a database name, a disk),
//                        the range a value may have, and the published threshold
//                        and how the instances of a counter are stored (Rollup): one row for the server, or one row for the server and the detail of its databases
//
//  The thresholds. A counter has one only where Microsoft publishes a value for it; every other counter is shown and never judged. For each counter:
//  the value, whether the state is bad above it (Over) or below it (Under), whether the figure judged is the worst value of the hour (Worst) or its
//  average (Average, where the published text says "on average"), and the page of Microsoft Learn that publishes it.
//
//    id  counter                                       threshold  direction  figure   published in
//     1  Submission Queue Length                       100        Over       Worst    Exchange Server 2010, Transport Server Counters
//     2  Poison Queue Length                           0          Over       Worst    Exchange Server 2010, Transport Server Counters
//     3  Unreachable Queue Length                      100        Over       Worst    Exchange Server 2010, Transport Server Counters
//     4  Internal Aggregate Delivery Queue Length      3000       Over       Worst    Exchange Server 2010, Transport Server Counters (all queues; a part over it puts the total over it)
//     5  External Aggregate Delivery Queue Length      3000       Over       Worst    Exchange Server 2010, Transport Server Counters (same)
//     6  Internal Largest Delivery Queue Length        200        Over       Worst    Exchange Server 2010, Transport Server Counters (the largest of the two is the largest queue)
//     7  External Largest Delivery Queue Length        200        Over       Worst    Exchange Server 2010, Transport Server Counters (same)
//     8  Retry Mailbox Delivery Queue Length           100        Over       Worst    Exchange Server 2010, Transport Server Counters
//     9  Internal Retry Remote Delivery Queue Length   100        Over       Worst    Exchange Server 2010, Transport Server Counters (remote retry; a part over it puts the total over it)
//    10  External Retry Remote Delivery Queue Length   100        Over       Worst    Exchange Server 2010, Transport Server Counters (same)
//    11  Retry Non-Smtp Delivery Queue Length          100        Over       Worst    Exchange Server 2010, Transport Server Counters
//    12  Messages Queued For Delivery                  none       -          -        none published under this name
//    13  Backpressure: Current Sustained Time          none       -          -        none published (the back pressure view judges it; its minutes are kept for any hour above 0)
//    14  % Processor Time                              75 %       Over       Average  Exchange 2013 Performance Counters
//    15  Processor Queue Length                        none       -          -        published per processor (5); the number of processors is not collected
//    16  Available MBytes                              none       -          -        published as 5 % of the memory of the server (Under); the memory is not collected
//    17  % Committed Bytes In Use                       80 %       Over       Worst    Exchange 2013 Performance Counters
//    18  % Free Space                                  none       -          -        none published for the machine counter (the queue database volume has its own limits)
//    19  Avg. Disk sec/Read                            0.020 s    Over       Average  Exchange Server 2010, Transport Server Counters (transport disk counters)
//    20  Avg. Disk sec/Write                           0.020 s    Over       Average  Exchange Server 2010, Transport Server Counters (transport disk counters)
//    21  % Time in GC                                  10 %       Over       Average  Exchange 2013 Performance Counters
//    37, 39, 40, 41, 42 (Mailbox servers): 50 ms, 20 ms, 10 ms, 50 ms, 50 ms, Over, Worst, Exchange 2013 Performance Counters
//  A counter that has a threshold is judged by its figure for the hour; a published "spike" limit is not judged.
//    CounterSetNames     the constant names of the collector set, its folder and its file
//    CounterCsvLanguage  everything in the form of the counter file that depends on the regional settings of the server: the order of the date, the
//                        decimal separator, the list separator, the text that stands for no value. One small table; nothing else in the engine knows them.
//                        The names of the objects and of the counters are written in the language of the server: Engine.CollectCounters.cs translates them to the
//                        English names of this list, and a name it cannot translate is an unknown column.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace ExchangeLogReport
{
    /// <summary>The constant names of the collector set that writes the counters, and of the folder and file it writes.</summary>
    public static class CounterSetNames
    {
        /// <summary>The name of the collector set on a server.</summary>
        public const string SetName = "ExchangeLogReport-Counters";
        /// <summary>The folder of the runs below the Windows folder of the server; Windows creates it at the first start of the set.</summary>
        public const string RootRelative = "Logs\\ExchangeLogReport";
        /// <summary>The folder of the runs as the definition of the collector set writes it: Windows expands the variable at each start.</summary>
        public const string RootDefinition = "%SystemRoot%\\" + RootRelative;
        /// <summary>The file of a run, in a folder of its own.</summary>
        public const string FileName = "counters.csv";
        /// <summary>The administrative share that shows the Windows folder of the server, whatever its drive. The only share this source reads.</summary>
        public const string ShareName = "ADMIN$";
        /// <summary>The folder of the counter name tables (perfc009.dat and the table of the language of the server), below the Windows folder.</summary>
        public const string TablesRelative = "System32";
        /// <summary>The kind of the files of the counters in source_file.</summary>
        public const string Kind = "Counters";
        /// <summary>The folder of the runs of a server as the collecting machine reads it, built from the configured name of the server and the constants above; null when the name is not a plausible server name.</summary>
        public static string ShareRoot(string server)
        {
            if (!PlausibleServerName(server)) return null;
            return "\\\\" + server + "\\" + ShareName + "\\" + RootRelative;
        }

        /// <summary>The folder of the counter name tables of a server as the collecting machine reads it; null when the name is not a plausible server name.</summary>
        public static string TablesFolder(string server)
        {
            if (!PlausibleServerName(server)) return null;
            return "\\\\" + server + "\\" + ShareName + "\\" + TablesRelative;
        }

        /// <summary>A host name: letters, digits, hyphen, underscore and dot, 1 to 255 characters, not starting with a dot or a hyphen.</summary>
        public static bool PlausibleServerName(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length > 255 || name[0] == '.' || name[0] == '-') return false;
            foreach (char c in name)
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.')) return false;
            return true;
        }

        /// <summary>The name of a run folder: the machine name, an underscore, the date and the number of the run (Windows writes it).</summary>
        public static bool IsRunFolderName(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length > 96) return false;
            int underscore = name.LastIndexOf('_');
            if (underscore < 1 || name.Length - underscore - 1 != 15) return false;
            for (int i = 0; i < underscore; i++)
            {
                char c = name[i];
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.')) return false;
            }
            for (int i = underscore + 1; i < name.Length; i++)
            {
                char c = name[i];
                if (i == underscore + 9) { if (c != '-') return false; }
                else if (c < '0' || c > '9') return false;
            }
            return true;
        }
    }

    /// <summary>
    /// What the form of the counter file holds that depends on the regional settings of the server. Every reader of the file asks this table and nothing
    /// else. The values are the ones that the file has whatever the language of the server.
    /// </summary>
    public static class CounterCsvLanguage
    {
        /// <summary>The separator of the fields of a line.</summary>
        public const byte FieldSeparator = (byte)',';
        /// <summary>The decimal separator of a number. A value written with another character is read as if it were the point.</summary>
        public const byte DecimalSeparator = (byte)'.';
        /// <summary>The order of the three parts of the date of the time column: M month, D day, Y year.</summary>
        public const string DateOrder = "MDY";
        /// <summary>The separator of the parts of the date, of the time, and of the fraction of a second in the time column.</summary>
        public const byte DateSeparator = (byte)'/', TimeSeparator = (byte)':', FractionSeparator = (byte)'.';
        /// <summary>The text that stands for no value (the first sample of a rate, an instance that is gone).</summary>
        public const string NoValue = " ";
        /// <summary>The text the first field of the header starts with.</summary>
        public const string HeaderMarker = "(PDH-CSV";

        static byte[] Bytes(string text) { return text == null ? new byte[0] : Encoding.Latin1.GetBytes(text); }

        /// <summary>The same for a text (the commands and the tests read a line as a string; the reader of the file works on bytes).</summary>
        public static bool TryParseTime(string text, out long localMs) { return TryParseTime(Bytes(text), out localMs); }
        public static bool TryParseOffsetMinutes(string first, out int minutes) { return TryParseOffsetMinutes(Bytes(first), out minutes); }
        public static bool TryParseNumber(string field, out double value) { return TryParseNumber(Bytes(field), out value); }
        public static bool IsNoValue(string field) { return IsNoValue(Bytes(field)); }

        /// <summary>The time column ("12/02/2026 18:19:15.384") as the local time of the server in milliseconds since 1970 (no zone is applied); false for any other text.</summary>
        public static bool TryParseTime(ReadOnlySpan<byte> text, out long localMs)
        {
            localMs = 0;
            int at = 0, part0, part1, part2;
            if (!Number(text, ref at, 4, out part0) || !Separator(text, ref at, DateSeparator) || !Number(text, ref at, 4, out part1) || !Separator(text, ref at, DateSeparator) || !Number(text, ref at, 4, out part2)) return false;
            int month = 0, day = 0, year = 0;
            for (int i = 0; i < 3; i++)
            {
                int value = i == 0 ? part0 : i == 1 ? part1 : part2;
                char which = DateOrder[i];
                if (which == 'M') month = value; else if (which == 'D') day = value; else year = value;
            }
            if (year < 1970 || year > 2200 || month < 1 || month > 12 || day < 1 || day > DateTime.DaysInMonth(year, month)) return false;
            if (at >= text.Length || text[at] != (byte)' ') return false;
            at++;
            int hour, minute, second, milli = 0;
            if (!Number(text, ref at, 2, out hour) || !Separator(text, ref at, TimeSeparator) || !Number(text, ref at, 2, out minute) || !Separator(text, ref at, TimeSeparator) || !Number(text, ref at, 2, out second)) return false;
            if (at < text.Length)
            {
                if (text[at] != FractionSeparator) return false;
                at++;
                int digits = 0;
                while (at < text.Length && text[at] >= (byte)'0' && text[at] <= (byte)'9' && digits < 3) { milli = milli * 10 + (text[at] - (byte)'0'); at++; digits++; }
                if (digits == 0) return false;
                for (int pad = digits; pad < 3; pad++) milli *= 10;
                while (at < text.Length && text[at] >= (byte)'0' && text[at] <= (byte)'9') at++;
                if (at != text.Length) return false;
            }
            if (hour > 23 || minute > 59 || second > 59) return false;
            long days = DaysSinceEpoch(year, month, day);
            localMs = ((days * 24 + hour) * 60 + minute) * 60000L + second * 1000L + milli;
            return true;
        }

        static bool Separator(ReadOnlySpan<byte> text, ref int at, byte expected)
        {
            if (at >= text.Length || text[at] != expected) return false;
            at++;
            return true;
        }

        static bool Number(ReadOnlySpan<byte> text, ref int at, int maxDigits, out int value)
        {
            value = 0;
            int start = at;
            while (at < text.Length && text[at] >= (byte)'0' && text[at] <= (byte)'9' && at - start < maxDigits) { value = value * 10 + (text[at] - (byte)'0'); at++; }
            return at > start;
        }

        /// <summary>Days from 1970-01-01 to a calendar date (proleptic Gregorian).</summary>
        static long DaysSinceEpoch(int year, int month, int day)
        {
            long y = month <= 2 ? year - 1 : year;
            long era = y / 400;
            long yoe = y - era * 400;
            long doy = (153L * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1;
            long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
            return era * 146097 + doe - 719468;
        }

        /// <summary>
        /// The offset of the header, in minutes: UTC is the time of a sample plus this offset. The first field of the header is
        /// "(PDH-CSV 4.0) (&lt;name of the zone&gt;)(&lt;offset&gt;)"; the name of the zone is text in the language of the server, the number after the last opening parenthesis is what is read.
        /// </summary>
        public static bool TryParseOffsetMinutes(ReadOnlySpan<byte> first, out int minutes)
        {
            minutes = 0;
            int end = first.Length;
            while (end > 0 && first[end - 1] == (byte)' ') end--;
            if (end < 3 || first[end - 1] != (byte)')') return false;
            int open = end - 2;
            while (open >= 0 && first[open] != (byte)'(') open--;
            if (open < 0) return false;
            int at = open + 1, sign = 1;
            if (at < end - 1 && (first[at] == (byte)'-' || first[at] == (byte)'+')) { if (first[at] == (byte)'-') sign = -1; at++; }
            int value = 0, digits = 0;
            while (at < end - 1 && first[at] >= (byte)'0' && first[at] <= (byte)'9' && digits < 5) { value = value * 10 + (first[at] - (byte)'0'); at++; digits++; }
            if (digits == 0 || at != end - 1) return false;
            minutes = sign * value;
            return minutes >= -1440 && minutes <= 1440;
        }

        /// <summary>Whether the bytes are the text that stands for no value.</summary>
        public static bool IsNoValue(ReadOnlySpan<byte> field)
        {
            if (field.Length == 0) return true;
            foreach (byte b in field) if (b != (byte)' ') return false;
            return true;
        }

        /// <summary>
        /// A number of the file: finite, the invariant culture (a decimal separator other than the point is replaced by the point before it is read), no thousands
        /// separator, at most 40 characters. false for anything else.
        /// </summary>
        public static bool TryParseNumber(ReadOnlySpan<byte> field, out double value)
        {
            value = 0;
            if (field.Length == 0 || field.Length > 40) return false;
            Span<byte> copy = stackalloc byte[40];
            for (int i = 0; i < field.Length; i++)
            {
                byte b = field[i];
                if (b == DecimalSeparator) b = (byte)'.';
                else if (b == (byte)'.' && DecimalSeparator != (byte)'.') return false;
                copy[i] = b;
            }
            if (!double.TryParse(copy.Slice(0, field.Length), NumberStyles.Float, CultureInfo.InvariantCulture, out value)) return false;
            return !double.IsNaN(value) && !double.IsInfinity(value);
        }
    }

    /// <summary>What a column of a counter is, once its instance is judged.</summary>
    internal enum InstanceKind
    {
        /// <summary>The path has no instance (Memory, System).</summary>
        None,
        /// <summary>One instance that stands for the whole server (_total, _Total, __Total__): the value is the one of the server.</summary>
        Total,
        /// <summary>Named instances kept by a rule of the list: processes, protocols, disks, domain controllers.</summary>
        Named,
        /// <summary>One instance per mailbox database; read only when the per-database counters are on.</summary>
        Database
    }

    /// <summary>
    /// How the instances of a counter become the one row that is stored for the server and the hour (perf_stat_hour, instance 0). The Health view shows a server, never the
    /// instance of a protocol, a process, a disk, a channel or a domain controller, so a counter that has instances is stored once, folded by the rule of what it measures.
    /// </summary>
    internal enum InstanceRollup
    {
        /// <summary>The counter has no instances to fold (a total, or a counter without an instance): its own series is the row.</summary>
        Single,
        /// <summary>
        /// The samples of every instance are pooled: n and sum run over all of them, so that sum / n is the average of the instances' samples, min is the least of the
        /// minima and max the greatest of the maxima. For a latency, a percentage or a level that has the same meaning on every instance.
        /// </summary>
        Pooled,
        /// <summary>
        /// At each sample the values of the instances are added, and n, sum, min and max describe that total. For a number of things (requests, threads, logs, operations
        /// a second) whose sum over the instances is the figure of the server.
        /// </summary>
        Total,
        /// <summary>At each sample the greatest value of the instances is taken, and n, sum, min and max describe it. For a state of which the worst instance is the state of the server.</summary>
        Worst
    }

    /// <summary>Whether a counter is in a bad state above its threshold or below it.</summary>
    internal enum ThresholdDirection { Over, Under }

    /// <summary>The figure of an hour that the threshold is compared to: the worst value (the highest for Over, the lowest for Under) or the average of the samples.</summary>
    internal enum ThresholdBasis { Worst, Average }

    /// <summary>One counter of the list.</summary>
    internal sealed class CounterDef
    {
        /// <summary>The number stored in perf_stat_hour and its sisters; never renumbered.</summary>
        public int Id;
        /// <summary>The object and the counter as Windows writes them in the header (the comparison ignores the case).</summary>
        public string Object, Name;
        /// <summary>Only a Mailbox server has it (an Edge Transport server has the transport and machine counters only).</summary>
        public bool MailboxOnly;
        public InstanceKind Kind;
        /// <summary>The rule of the instances kept: the instance as written in the file (printable ASCII, at most MaxInstanceName characters), the name to keep, or null to refuse it; "" is the server itself.</summary>
        public Func<string, string> Instance;
        /// <summary>Two columns of one counter that keep the same name are read as one series, the larger value of the two (the worker processes of IIS).</summary>
        public bool MergeSameName;
        /// <summary>A value outside this range is refused and counted.</summary>
        public double Min, Max;
        /// <summary>The limit Microsoft publishes, above which the counter is in a bad state; NaN when none is published.</summary>
        public double Threshold = double.NaN;
        /// <summary>The unit, for the people who read the tables.</summary>
        public string Unit;
        /// <summary>How the instances are folded into the row of the server. For a counter of the databases it is the row of the server; the databases of the list are kept apart by KeepsDetail.</summary>
        public InstanceRollup Rollup;
        /// <summary>A counter of the databases whose instances are also stored one by one (perf_detail_hour, the databases above a threshold or among the worst of the hour): the ones the Health view reads.</summary>
        public bool KeepsDetail;

        /// <summary>The minutes of an hour are kept when its highest value is above this, for a counter that has no threshold but whose every non-zero value matters; NaN: none.</summary>
        public double MinutesAbove = double.NaN;
        /// <summary>The instances of the counter are also stored one by one for each hour (perf_detail_hour): what the counter says of each process, and which process said nothing.</summary>
        public bool KeepsInstances;
        public bool HasMinutesAbove { get { return !double.IsNaN(MinutesAbove); } }
        /// <summary>Over: bad above the threshold; Under: bad below it.</summary>
        public ThresholdDirection Direction;
        /// <summary>The figure of an hour that is judged.</summary>
        public ThresholdBasis Basis;

        public bool PerDatabase { get { return Kind == InstanceKind.Database; } }
        public bool HasThreshold { get { return !double.IsNaN(Threshold); } }

        /// <summary>The figure of an hour (or of a day) that the threshold judges, from its samples, sum, lowest and highest value.</summary>
        public double Figure(long n, double sum, double min, double max)
        {
            if (Basis == ThresholdBasis.Average) return n > 0 ? sum / n : 0;
            return Direction == ThresholdDirection.Under ? min : max;
        }

        /// <summary>Whether a figure is in a bad state; false when the counter has no threshold.</summary>
        public bool IsOver(double figure)
        {
            if (!HasThreshold) return false;
            return Direction == ThresholdDirection.Under ? figure < Threshold : figure > Threshold;
        }

        /// <summary>
        /// The figure as a multiple of the threshold: above 1 is bad, from CounterCatalogue.NearFraction to 1 is near, above 2 is more than twice. A threshold of 0 (a counter that
        /// must stay at 0) gives 2 for any value above 0. An Under threshold is read the other way (the threshold divided by the figure, at most 100). 0 when there is no threshold.
        /// </summary>
        public double Ratio(double figure)
        {
            if (!HasThreshold) return 0;
            if (Direction == ThresholdDirection.Under) return figure <= 0 ? 100 : Math.Min(100, Threshold / figure);
            if (Threshold == 0) return figure > 0 ? 2 : 0;
            return figure / Threshold;
        }

        /// <summary>Whether a figure is at or beyond the near fraction of the threshold, over it included (the hours whose minutes are kept).</summary>
        public bool Approaches(double figure)
        {
            if (!HasThreshold) return false;
            if (Threshold == 0) return figure > 0;
            return Direction == ThresholdDirection.Under ? figure <= Threshold / CounterCatalogue.NearFraction : figure >= CounterCatalogue.NearFraction * Threshold;
        }
    }

    /// <summary>The counters the tool reads. A constant: no key of the configuration extends it.</summary>
    internal static class CounterCatalogue
    {
        /// <summary>An hour is near its threshold from this part of the threshold on: the minutes of the hour are kept.</summary>
        public const double NearFraction = 0.8;
        /// <summary>The largest name of an instance that is kept; a longer name is cut.</summary>
        public const int MaxInstanceName = 128;
        /// <summary>How many databases (or other instances) of one counter are kept for the hour that is worst.</summary>
        public const int WorstInstances = 5;

        // Ranges: what a value can be on a healthy or a sick server; anything else is a damaged file.
        const double CountMax = 1e9, PercentMax = 101, MillisecondMax = 86400000, SecondMax = 3600, LongSecondMax = 1e8, MegabyteMax = 1e8, QueueLengthMax = 1e6;

        static readonly string[] ThrottlingProcesses = { "edgetransport", "msexchangefrontendtransport", "msexchangedelivery", "msexchangesubmission" };
        static readonly string[] HttpProxyProtocols = { "autodiscover", "eas", "ecp", "ews", "mapi", "oab", "owa", "powershell", "rpchttp" };
        static readonly string[] ManagedProcesses = {
            "EdgeTransport", "MSExchangeTransport", "MSExchangeFrontendTransport", "MSExchangeDelivery", "MSExchangeSubmission", "Microsoft.Exchange.Store.Service",
            "Microsoft.Exchange.Store.Worker", "Microsoft.Exchange.RpcClientAccess.Service", "msexchangerepl", "w3wp" };
        const string StoreInstancePrefix = "Information Store - ", StoreInstanceSuffix = "/_Total";

        const string Queues = "MSExchangeTransport Queues", Throttling = "MSExchangeTransport ResourceThrottling";

        static Func<string, string> TotalOnly(string total) { return name => string.Equals(name, total, StringComparison.OrdinalIgnoreCase) ? "" : null; }

        static Func<string, string> OneOf(string[] names)
        {
            return name => { foreach (string n in names) if (string.Equals(name, n, StringComparison.OrdinalIgnoreCase)) return n; return null; };
        }

        static bool Chars(string text, bool backslash)
        {
            if (text.Length == 0 || text.Length > MaxInstanceName) return false;
            foreach (char c in text)
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || (backslash && c == '\\'))) return false;
            return true;
        }

        /// <summary>A volume by its letter ("C:") or by the folder it is mounted in ("C:\Mounts\DB1"); not the total, not a volume without a name.</summary>
        static string Disk(string name)
        {
            if (name.Length < 2 || !(((name[0] >= 'a' && name[0] <= 'z') || (name[0] >= 'A' && name[0] <= 'Z')) && name[1] == ':')) return null;
            if (name.Length == 2) return char.ToUpperInvariant(name[0]) + ":";
            if (name[2] != '\\') return null;
            for (int i = 3; i < name.Length; i++) if (name[i] < ' ' || name[i] == '?') return null;
            return char.ToUpperInvariant(name[0]) + name.Substring(1);
        }

        /// <summary>A process of the list; the number an instance of the same name gets ("w3wp#3") is not part of the name.</summary>
        static string Process(string name)
        {
            int hash = name.IndexOf('#');
            string baseName = hash < 0 ? name : name.Substring(0, hash);
            if (hash >= 0) for (int i = hash + 1; i < name.Length; i++) if (name[i] < '0' || name[i] > '9') return null;
            foreach (string n in ManagedProcesses) if (string.Equals(baseName, n, StringComparison.OrdinalIgnoreCase)) return n;
            return null;
        }

        /// <summary>
        /// A database as the database object of the engine writes it: "Information Store - name/_Total", the name as it was typed. "Information Store/_Total" is the sum of the
        /// store, and the instances of the replication service ("msexchangerepl/name?SERVER_PassiveInBlockMode", the verifiers and the placeholders) and of the transport are not
        /// databases of the store: a database has one series whatever the role of its copy on the server, and a database that is only passive here is read by its store instance.
        /// </summary>
        static string Database(string name)
        {
            if (!name.StartsWith(StoreInstancePrefix, StringComparison.OrdinalIgnoreCase) || !name.EndsWith(StoreInstanceSuffix, StringComparison.OrdinalIgnoreCase)) return null;
            int length = name.Length - StoreInstancePrefix.Length - StoreInstanceSuffix.Length;
            if (length <= 0) return null;
            string database = name.Substring(StoreInstancePrefix.Length, length);
            return string.Equals(database, "_total", StringComparison.OrdinalIgnoreCase) ? null : database;
        }

        /// <summary>A database as the store and replication objects write it: its name alone, in lower case; the total is not a database.</summary>
        static string DatabaseOnly(string name)
        {
            if (name.IndexOf('/') >= 0 || string.Equals(name, "_total", StringComparison.OrdinalIgnoreCase)) return null;
            return name;
        }

        static string Application(string name) { return string.Equals(name, "__Total__", StringComparison.OrdinalIgnoreCase) ? "" : null; }

        static string DomainController(string name) { return Chars(name, false) ? name : null; }

        static string SecureChannel(string name)
        {
            if (string.Equals(name, "_Total", StringComparison.OrdinalIgnoreCase)) return "";
            string bare = name.StartsWith("\\\\", StringComparison.Ordinal) ? name.Substring(2) : name;
            return Chars(bare, false) ? name : null;
        }

        static CounterDef Counter(int id, string obj, string name, InstanceKind kind, Func<string, string> instance, double min, double max, string unit, bool mailbox = false, double threshold = double.NaN, bool merge = false,
            InstanceRollup rollup = InstanceRollup.Single, bool detail = false, ThresholdBasis basis = ThresholdBasis.Worst, ThresholdDirection direction = ThresholdDirection.Over, double minutesAbove = double.NaN, bool instances = false)
        {
            return new CounterDef { Id = id, Object = obj, Name = name, Kind = kind, Instance = instance, Min = min, Max = max, Unit = unit, MailboxOnly = mailbox, Threshold = threshold, MergeSameName = merge, Rollup = rollup, KeepsDetail = detail, Basis = basis, Direction = direction, MinutesAbove = minutesAbove, KeepsInstances = instances };
        }

        // The rule of the instances of each counter that has some (Rollup), and why:
        //   13 Worst   the sustained time of back pressure of four transport processes: the state of the server is the state of the worst process; adding durations would measure nothing.
//              The counter reads 0 until a pressure has lasted about five minutes, then the seconds the pressure has lasted (300 and more) until it ends: a pressure that
//              is shorter leaves no value. Each process is also stored for each hour (KeepsInstances), so that a process that gave no value in an hour can be told.
        //   18 Pooled  the free space of the disks, a percentage with the same meaning on each disk: the average of the disks, the lowest and the highest of them
        //   19 Pooled  20 Pooled  the latency of the disks: an average time, the same meaning on each disk
        //   21 Pooled  the time in garbage collection, a percentage of the same meaning in each process
        //   27 Pooled  the processing latency of the protocols of the proxy: an average time; each sample of a protocol counts once, as the requests of each are not read
        //   28 Total   29 Total  the requests in progress and the requests a second of the protocols of the proxy: the server has the requests of all its protocols
        //   37 Pooled  39 Pooled  40 Pooled  the latencies of the databases: an average time of the same meaning in each database (the databases are kept one by one as well, KeepsDetail)
        //   38 Total   the operations a second of the databases: the server does the operations of all its databases
        //   41 Pooled  42 Pooled  the time of an LDAP read and of a search: a latency of the same meaning on each domain controller; the greatest of them is the figure that is judged
        //   43 Total   the threads that wait for the semaphore of a secure channel: the server has the waiting threads of all its channels
        //   44 Pooled  the average hold time of the semaphore: an average time of the same meaning on each channel
        //   45 Pooled  the copy queue of the databases: the average of the databases, the shortest and the longest (the databases are kept one by one as well)
        //   46 Total   the replay queue: the logs that wait to be replayed on the server are the ones of all its databases
        // When the header has the series of the server itself (the _Total instance of a counter that has one), that series is the row and the instances are not read for the counter.

        /// <summary>Every counter, in the order of the numbers.</summary>
        internal static readonly CounterDef[] All = Build();

        static CounterDef[] Build()
        {
            var total = TotalOnly("_total");
            var list = new List<CounterDef>
            {
                Counter(1, Queues, "Submission Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(2, Queues, "Poison Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 0),
                Counter(3, Queues, "Unreachable Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(4, Queues, "Internal Aggregate Delivery Queue Length (All Internal Queues)", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 3000),
                Counter(5, Queues, "External Aggregate Delivery Queue Length (All External Queues)", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 3000),
                Counter(6, Queues, "Internal Largest Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 200),
                Counter(7, Queues, "External Largest Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 200),
                Counter(8, Queues, "Retry Mailbox Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(9, Queues, "Internal Retry Remote Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(10, Queues, "External Retry Remote Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(11, Queues, "Retry Non-Smtp Delivery Queue Length", InstanceKind.Total, total, 0, CountMax, "messages", threshold: 100),
                Counter(12, Queues, "Messages Queued For Delivery", InstanceKind.Total, total, 0, CountMax, "messages"),
                Counter(13, Throttling, "Backpressure: Current Sustained Time in seconds", InstanceKind.Named, OneOf(ThrottlingProcesses), 0, LongSecondMax, "seconds", rollup: InstanceRollup.Worst, minutesAbove: 0, instances: true),
                Counter(14, "Processor", "% Processor Time", InstanceKind.Total, TotalOnly("_Total"), 0, PercentMax, "percent", threshold: 75, basis: ThresholdBasis.Average),
                Counter(15, "System", "Processor Queue Length", InstanceKind.None, null, 0, QueueLengthMax, "threads"),
                Counter(16, "Memory", "Available MBytes", InstanceKind.None, null, 0, MegabyteMax, "MB"),
                Counter(17, "Memory", "% Committed Bytes In Use", InstanceKind.None, null, 0, PercentMax, "percent", threshold: 80),
                Counter(18, "LogicalDisk", "% Free Space", InstanceKind.Named, Disk, 0, PercentMax, "percent", rollup: InstanceRollup.Pooled),
                Counter(19, "LogicalDisk", "Avg. Disk sec/Read", InstanceKind.Named, Disk, 0, SecondMax, "seconds", threshold: 0.020, rollup: InstanceRollup.Pooled, basis: ThresholdBasis.Average),
                Counter(20, "LogicalDisk", "Avg. Disk sec/Write", InstanceKind.Named, Disk, 0, SecondMax, "seconds", threshold: 0.020, rollup: InstanceRollup.Pooled, basis: ThresholdBasis.Average),
                Counter(21, ".NET CLR Memory", "% Time in GC", InstanceKind.Named, Process, 0, PercentMax, "percent", threshold: 10, merge: true, rollup: InstanceRollup.Pooled, basis: ThresholdBasis.Average),
                Counter(22, "MSExchange MapiHttp Emsmdb", "Averaged Latency", InstanceKind.None, null, 0, MillisecondMax, "ms", true),
                Counter(23, "MSExchange MapiHttp Emsmdb", "Active User Count", InstanceKind.None, null, 0, CountMax, "users", true),
                Counter(24, "MSExchange RpcClientAccess", "RPC Averaged Latency", InstanceKind.None, null, 0, MillisecondMax, "ms", true),
                Counter(25, "MSExchange RpcClientAccess", "RPC Requests", InstanceKind.None, null, 0, CountMax, "requests", true),
                Counter(26, "MSExchange RpcClientAccess", "Active User Count", InstanceKind.None, null, 0, CountMax, "users", true),
                Counter(27, "MSExchange HttpProxy", "Average ClientAccess Server Processing Latency", InstanceKind.Named, OneOf(HttpProxyProtocols), 0, MillisecondMax, "ms", true, rollup: InstanceRollup.Pooled),
                Counter(28, "MSExchange HttpProxy", "Outstanding Proxy Requests", InstanceKind.Named, OneOf(HttpProxyProtocols), 0, CountMax, "requests", true, rollup: InstanceRollup.Total),
                Counter(29, "MSExchange HttpProxy", "Proxy Requests/Sec", InstanceKind.Named, OneOf(HttpProxyProtocols), 0, CountMax, "requests per second", true, rollup: InstanceRollup.Total),
                Counter(30, "MSExchange ActiveSync", "Average Request Time", InstanceKind.None, null, 0, MillisecondMax, "ms", true),
                Counter(31, "MSExchange ActiveSync", "Requests/sec", InstanceKind.None, null, 0, CountMax, "requests per second", true),
                Counter(32, "MSExchange OWA", "Average Response Time", InstanceKind.None, null, 0, MillisecondMax, "ms", true),
                Counter(33, "MSExchange OWA", "Requests/sec", InstanceKind.None, null, 0, CountMax, "requests per second", true),
                Counter(34, "MSExchangeWS", "Average Response Time", InstanceKind.None, null, 0, MillisecondMax, "ms", true),
                Counter(35, "ASP.NET", "Requests Queued", InstanceKind.None, null, 0, CountMax, "requests", true),
                Counter(36, "ASP.NET Applications", "Requests in Application Queue", InstanceKind.Total, Application, 0, CountMax, "requests", true),
                Counter(37, "MSExchangeIS Store", "RPC Average Latency", InstanceKind.Database, DatabaseOnly, 0, MillisecondMax, "ms", true, 50, rollup: InstanceRollup.Pooled, detail: true),
                Counter(38, "MSExchangeIS Store", "RPC Operations/sec", InstanceKind.Database, DatabaseOnly, 0, CountMax, "operations per second", true, rollup: InstanceRollup.Total),
                Counter(39, "MSExchange Database ==> Instances", "I/O Database Reads (Attached) Average Latency", InstanceKind.Database, Database, 0, MillisecondMax, "ms", true, 20, rollup: InstanceRollup.Pooled, detail: true),
                Counter(40, "MSExchange Database ==> Instances", "I/O Log Writes Average Latency", InstanceKind.Database, Database, 0, MillisecondMax, "ms", true, 10, rollup: InstanceRollup.Pooled, detail: true),
                Counter(41, "MSExchange ADAccess Domain Controllers", "LDAP Read Time", InstanceKind.Named, DomainController, 0, MillisecondMax, "ms", true, 50, rollup: InstanceRollup.Pooled),
                Counter(42, "MSExchange ADAccess Domain Controllers", "LDAP Search Time", InstanceKind.Named, DomainController, 0, MillisecondMax, "ms", true, 50, rollup: InstanceRollup.Pooled),
                Counter(43, "Netlogon", "Semaphore Waiters", InstanceKind.Named, SecureChannel, 0, QueueLengthMax, "threads", true, rollup: InstanceRollup.Total),
                Counter(44, "Netlogon", "Average Semaphore Hold Time", InstanceKind.Named, SecureChannel, 0, MillisecondMax, "ms", true, rollup: InstanceRollup.Pooled),
                Counter(45, "MSExchange Replication", "CopyQueueLength", InstanceKind.Database, DatabaseOnly, 0, CountMax, "logs", true, rollup: InstanceRollup.Pooled, detail: true),
                Counter(46, "MSExchange Replication", "ReplayQueueLength", InstanceKind.Database, DatabaseOnly, 0, CountMax, "logs", true, rollup: InstanceRollup.Total)
            };
            return list.ToArray();
        }

        static readonly Dictionary<string, List<CounterDef>> ByObject = Index();

        static Dictionary<string, List<CounterDef>> Index()
        {
            var map = new Dictionary<string, List<CounterDef>>(StringComparer.OrdinalIgnoreCase);
            foreach (var counter in All)
            {
                List<CounterDef> list;
                if (!map.TryGetValue(counter.Object, out list)) map[counter.Object] = list = new List<CounterDef>();
                list.Add(counter);
            }
            return map;
        }

        /// <summary>The English names of the objects and of the counters of the list: the names that a translation of a header can end on.</summary>
        static readonly HashSet<string> PlannedNames = PlannedNameSet();

        static HashSet<string> PlannedNameSet()
        {
            var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var counter in All) { set.Add(counter.Object); set.Add(counter.Name); }
            return set;
        }

        /// <summary>Whether a name is the English name of an object or of a counter of the list.</summary>
        internal static bool IsPlannedName(string name) { return name != null && PlannedNames.Contains(name); }

        /// <summary>The counter of an object of the list with this name (both in English, any case); null when there is none.</summary>
        internal static CounterDef Planned(string obj, string name)
        {
            List<CounterDef> list;
            if (obj == null || name == null || !ByObject.TryGetValue(obj, out list)) return null;
            foreach (var counter in list) if (string.Equals(counter.Name, name, StringComparison.OrdinalIgnoreCase)) return counter;
            return null;
        }

        /// <summary>The counter with this number; null when there is none.</summary>
        internal static CounterDef ById(int id)
        {
            foreach (var counter in All) if (counter.Id == id) return counter;
            return null;
        }

        /// <summary>The counters of a role: Mailbox has all of them, Edge the transport and the machine counters.</summary>
        internal static IEnumerable<CounterDef> ForRole(string role)
        {
            bool edge = string.Equals(role, "Edge", StringComparison.OrdinalIgnoreCase);
            foreach (var counter in All) if (!(edge && counter.MailboxOnly)) yield return counter;
        }

        /// <summary>
        /// The counter a column of the header is, and the instance it keeps. The column is "\\MACHINE\object(instance)\counter" or "\object\counter"; the machine name is dropped
        /// and never kept. false for a column that is not in the list or whose instance the rule refuses.
        /// </summary>
        internal static bool TryColumn(string column, out CounterDef counter, out string instance)
        {
            counter = null; instance = null;
            if (column == null) return false;
            string path = column.Trim();
            if (path.StartsWith("\\\\", StringComparison.Ordinal))
            {
                int slash = path.IndexOf('\\', 2);
                if (slash < 0) return false;
                path = path.Substring(slash);
            }
            if (path.Length < 4 || path[0] != '\\') return false;
            int open = path.IndexOf('(', 1), separator = path.IndexOf('\\', 1);
            string obj;
            if (open >= 0 && (separator < 0 || open < separator)) obj = path.Substring(1, open - 1);
            else if (separator > 0) obj = path.Substring(1, separator - 1);
            else return false;
            string rest = path.Substring(1 + obj.Length);
            List<CounterDef> candidates;
            if (!ByObject.TryGetValue(obj, out candidates)) return false;
            foreach (var candidate in candidates)
            {
                string written = candidate.Name;
                if (candidate.Kind == InstanceKind.None)
                {
                    if (string.Equals(rest, "\\" + written, StringComparison.OrdinalIgnoreCase)) { counter = candidate; instance = ""; return true; }
                    continue;
                }
                string tail = ")\\" + written;
                if (rest.Length >= 2 + tail.Length && rest[0] == '(' && rest.EndsWith(tail, StringComparison.OrdinalIgnoreCase))
                {
                    string name = Clean(rest.Substring(1, rest.Length - 1 - tail.Length));
                    string kept = candidate.Instance(name);
                    if (kept == null) return false;
                    counter = candidate; instance = kept;
                    return true;
                }
            }
            return false;
        }

        /// <summary>A text of the file as printable ASCII, at most MaxInstanceName characters: control characters and everything outside ASCII become a question mark.</summary>
        internal static string Clean(string text)
        {
            if (text == null) return "";
            int length = Math.Min(text.Length, MaxInstanceName);
            var builder = new StringBuilder(length);
            for (int i = 0; i < length; i++)
            {
                char c = text[i];
                builder.Append(c >= ' ' && c <= '~' ? c : '?');
            }
            return builder.ToString();
        }
    }
}
