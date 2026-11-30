// =============================================================================
//  Exchange Log Report - engine, collection of the transport history
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The queue log, the connectivity log and the performance log (kinds QueueLog, Connectivity and PerfLog of the collector). The parse stage of a
//  kind reads the new part of a file and returns the new read position; the apply stage writes what the parse stage kept.
//
//  Nothing is stored per sample. A file adds to buckets and every column of a bucket is additive (a count, a sum, a minimum, a maximum, the
//  counts of a logarithmic histogram), so that two files that feed one bucket (a rotation, a service restart, a file read in two collections)
//  leave it exactly as one file would have:
//    queue_stat_5m       one row per server, 5-minute bucket, metric and source
//    queue_stat_hour     the same per UTC hour, with the histogram that gives the percentiles
//    queue_nexthop_hour  one row per server, hour and next hop (connectivity log), the busiest hops of an hour and one row for the others
//    transport_episode   service starts (the queue log and the connectivity log both write them)
//  The performance log (PerfLog) is not read by the parse threads: Engine.CollectPerfLog.cs reads its closed segments one at a time, after the text
//  logs are committed, and hands the buckets to the apply stage below (source 2, sixteen counters). Its parse stage here leaves a file where it was.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The numbers stored in queue_metric and in the source columns of the queue history tables; once written they are never renumbered.</summary>
    internal static class QueueMetrics
    {
        // queue_metric.id
        public const int Messages = 1, Poison = 2, SubmissionQueue = 3, LargestQueue = 4, LargestDeferredQueue = 5;
        // the source columns: 1 queue log, 2 performance log, 3 connectivity log, 4 estimate from the stored events
        public const int SourceQueueLog = 1, SourcePerformanceLog = 2, SourceConnectivity = 3, SourceEstimate = 4;
        public static readonly string[] Names = { null, "Messages", "Poison", "SubmissionQueue", "LargestQueue", "LargestDeferredQueue" };

        // The counters of the performance log (PerfLogCounters). Poison and SubmissionQueue are the same quantities as the ones the queue log gives (told apart by
        // the source column); the others are new: 6 to 15 the queue lengths, 16 to 19 the sustained back-pressure time of the four transport processes.
        public const int Unreachable = 6, InternalDeliveryQueue = 7, ExternalDeliveryQueue = 8, InternalLargestQueue = 9, ExternalLargestQueue = 10, RetryMailboxQueue = 11,
            InternalRetryQueue = 12, ExternalRetryQueue = 13, RetryNonSmtpQueue = 14, MessagesQueuedForDelivery = 15,
            BackPressureEdgeTransport = 16, BackPressureFrontEndTransport = 17, BackPressureDelivery = 18, BackPressureSubmission = 19;
        public static readonly string[] PerfLogNames = { "Poison", "SubmissionQueue", "Unreachable", "InternalDeliveryQueue", "ExternalDeliveryQueue", "InternalLargestQueue", "ExternalLargestQueue",
            "RetryMailboxQueue", "InternalRetryQueue", "ExternalRetryQueue", "RetryNonSmtpQueue", "MessagesQueuedForDelivery", "BackPressureEdgeTransport", "BackPressureFrontEndTransport",
            "BackPressureDelivery", "BackPressureSubmission" };
        public static readonly int[] PerfLogMetrics = { Poison, SubmissionQueue, Unreachable, InternalDeliveryQueue, ExternalDeliveryQueue, InternalLargestQueue, ExternalLargestQueue,
            RetryMailboxQueue, InternalRetryQueue, ExternalRetryQueue, RetryNonSmtpQueue, MessagesQueuedForDelivery, BackPressureEdgeTransport, BackPressureFrontEndTransport,
            BackPressureDelivery, BackPressureSubmission };

        /// <summary>The metrics a source writes, as (id, name) pairs for queue_metric.</summary>
        public static IEnumerable<KeyValuePair<int, string>> MetricsOf(int source)
        {
            if (source == SourcePerformanceLog)
            {
                for (int i = 0; i < PerfLogMetrics.Length; i++) yield return new KeyValuePair<int, string>(PerfLogMetrics[i], PerfLogNames[i]);
                yield break;
            }
            for (int m = 1; m < Names.Length; m++) yield return new KeyValuePair<int, string>(m, Names[m]);
        }

        /// <summary>The row of queue_nexthop_hour that holds the next hops that are not among the busiest of their hour.</summary>
        public const string OtherNextHop = "(other)";
        /// <summary>Next hops kept per server and hour; the others are added to OtherNextHop.</summary>
        public const int NextHopsPerHour = 50;
        /// <summary>A figure above this is not a queue length (log noise or a hostile file).</summary>
        public const long MaxCount = 100000000L;
    }

    /// <summary>
    /// The percentile histogram of a queue_stat_hour row: counts per logarithmic bin (twelve bins per decade, so a bin is about 21 % wide), bin 0
    /// for the value 0. Stored sparsely: a byte for the bin and the count as a variable-length number, for each non-empty bin.
    /// </summary>
    internal static class QueueHist
    {
        public const int Bins = 128, PerDecade = 12;

        public static int Bin(double value)
        {
            if (!(value >= 1)) return 0;
            int bin = 1 + (int)Math.Floor(Math.Log10(value) * PerDecade);
            return bin >= Bins ? Bins - 1 : bin;
        }

        /// <summary>The smallest value of a bin.</summary>
        public static double Lower(int bin) { return bin <= 0 ? 0 : Math.Pow(10, (bin - 1) / (double)PerDecade); }

        public static byte[] Encode(long[] counts)
        {
            var bytes = new List<byte>();
            for (int i = 0; i < counts.Length && i < Bins; i++)
            {
                if (counts[i] <= 0) continue;
                bytes.Add((byte)i);
                ulong v = (ulong)counts[i];
                while (v >= 0x80) { bytes.Add((byte)(v | 0x80)); v >>= 7; }
                bytes.Add((byte)v);
            }
            return bytes.Count == 0 ? null : bytes.ToArray();
        }

        /// <summary>Adds the counts of a stored histogram to counts; a malformed tail is ignored.</summary>
        public static void Decode(object stored, long[] counts)
        {
            var blob = stored as byte[];
            if (blob == null) return;
            int p = 0;
            while (p < blob.Length)
            {
                int bin = blob[p++];
                ulong v = 0; int shift = 0; bool done = false;
                while (p < blob.Length && shift <= 56)
                {
                    byte b = blob[p++];
                    v |= (ulong)(b & 0x7F) << shift;
                    shift += 7;
                    if ((b & 0x80) == 0) { done = true; break; }
                }
                if (!done) return;
                if (bin < counts.Length && v <= long.MaxValue) counts[bin] += (long)v;
            }
        }

        /// <summary>
        /// The value at the quantile q (0 to 1) of the counted samples, interpolated inside its bin and kept between the minimum and the maximum
        /// the row recorded; NaN when nothing is counted.
        /// </summary>
        public static double Quantile(long[] counts, double q, double min, double max)
        {
            long total = 0;
            foreach (long c in counts) total += c;
            if (total == 0) return double.NaN;
            double target = Math.Max(1, Math.Ceiling(q * total)), before = 0;
            for (int i = 0; i < counts.Length; i++)
            {
                if (counts[i] == 0) continue;
                if (before + counts[i] >= target)
                {
                    if (i == 0) return Math.Max(min, 0);
                    double lo = Lower(i), hi = i >= Bins - 1 ? lo : Lower(i + 1), v = lo + (target - before) / counts[i] * (hi - lo);
                    return Math.Min(Math.Max(v, min), max);
                }
                before += counts[i];
            }
            return max;
        }
    }

    /// <summary>What one parsed file adds to the transport history, kept between its parse stage and its apply stage.</summary>
    internal sealed class TransportAcc
    {
        internal sealed class Sample { public long N; public double Sum, Min = double.MaxValue, Max = double.MinValue; public void Add(double v) { N++; Sum += v; if (v < Min) Min = v; if (v > Max) Max = v; } }
        internal sealed class HourSample { public readonly Sample Stat = new Sample(); public readonly long[] Bins = new long[QueueHist.Bins]; public void Add(double v) { Stat.Add(v); Bins[QueueHist.Bin(v)]++; } }
        internal sealed class Hop { public long Sessions, Failed, Messages, Bytes, QueueMax, QueueSum; }

        public readonly Dictionary<(long, int), Sample> Five = new Dictionary<(long, int), Sample>();
        public readonly Dictionary<(long, int), HourSample> Hours = new Dictionary<(long, int), HourSample>();
        public readonly HashSet<long> Starts = new HashSet<long>();
        public readonly Dictionary<(long, string), Hop> Hops = new Dictionary<(long, string), Hop>();
        readonly Dictionary<long, int> _hopsOfHour = new Dictionary<long, int>();
        /// <summary>Column names of the header this version does not read, and the event ids it does not know (a few of each, to warn once).</summary>
        public readonly SortedSet<string> UnknownColumns = new SortedSet<string>(StringComparer.OrdinalIgnoreCase), UnknownEvents = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);

        public void Add(long timeMs, int metric, double value)
        {
            long five = timeMs - ((timeMs % Store.QueueBucketMs + Store.QueueBucketMs) % Store.QueueBucketMs), hour = Store.FloorHour(timeMs);
            Sample s;
            if (!Five.TryGetValue((five, metric), out s)) Five[(five, metric)] = s = new Sample();
            s.Add(value);
            HourSample h;
            if (!Hours.TryGetValue((hour, metric), out h)) Hours[(hour, metric)] = h = new HourSample();
            h.Add(value);
        }

        /// <summary>The next hop of an hour; a hop beyond the first 200 of its hour is counted with the others.</summary>
        public Hop HopOf(long timeMs, string nextHop)
        {
            long hour = Store.FloorHour(timeMs);
            Hop h;
            if (Hops.TryGetValue((hour, nextHop), out h)) return h;
            int count; _hopsOfHour.TryGetValue(hour, out count);
            if (count >= 200)
            {
                if (!Hops.TryGetValue((hour, QueueMetrics.OtherNextHop), out h)) Hops[(hour, QueueMetrics.OtherNextHop)] = h = new Hop();
                return h;
            }
            _hopsOfHour[hour] = count + 1;
            Hops[(hour, nextHop)] = h = new Hop();
            return h;
        }

        public bool Empty { get { return Five.Count == 0 && Starts.Count == 0 && Hops.Count == 0; } }
    }

    public sealed partial class Collector
    {
        // The accumulators of the files being read, by file: the parse thread fills one, the apply thread writes it and drops it.
        static readonly ConditionalWeakTable<ParseContext, TransportAcc> TransportAccs = new ConditionalWeakTable<ParseContext, TransportAcc>();

        static readonly string[] QueueLogColumns = { "Timestamp", "SequenceNumber", "EventId", "QueueIdentity", "Status", "DeliveryType", "NextHopDomain", "NextHopKey",
            "MessageCount", "DeferredMessageCount", "LockedMessageCount", "IncomingRate", "OutgoingRate", "Velocity", "NextHopCategory", "RiskLevel", "OutboundIPPool",
            "NextHopConnector", "TlsDomain", "LastError", "Data", "CustomData" };
        static readonly string[] ConnectivityColumns = { "date-time", "session", "source", "Destination", "direction", "description" };

        /// <summary>A numeric option of the collector that this engine may or may not have (the host copies an option only when the field exists); 0 when it has not.</summary>
        long OptionalLong(string name)
        {
            var field = typeof(CollectorOptions).GetField(name, BindingFlags.Public | BindingFlags.Instance);
            return field != null && field.FieldType == typeof(long) ? (long)field.GetValue(_o) : 0;
        }

        static TransportAcc AccOf(ParseContext c)
        {
            var acc = new TransportAcc();
            TransportAccs.Remove(c);
            TransportAccs.Add(c, acc);
            return acc;
        }

        /// <summary>Header names that are not in the list this version reads (at most eight kept, each at most 40 characters).</summary>
        static void NoteUnknownColumns(TransportAcc acc, string fields, string[] known)
        {
            if (fields == null) return;
            string list = fields.StartsWith("#Fields:", StringComparison.OrdinalIgnoreCase) ? fields.Substring(8) : fields;
            foreach (string raw in list.Split(','))
            {
                string name = raw.Trim();
                if (name.Length == 0) continue;
                if (known.Any(k => string.Equals(k, name, StringComparison.OrdinalIgnoreCase))) continue;
                if (acc.UnknownColumns.Count < 8) acc.UnknownColumns.Add(CleanText(name, 40));
            }
        }

        /// <summary>A text of a log as a single line of printable characters, at most max long: control characters become spaces.</summary>
        static string CleanText(string text, int max)
        {
            if (text == null) return null;
            if (text.Length > max) text = text.Substring(0, max);
            bool clean = true;
            foreach (char ch in text) if (ch < ' ' || ch == 0x7F) { clean = false; break; }
            if (clean) return text;
            var chars = text.ToCharArray();
            for (int i = 0; i < chars.Length; i++) if (chars[i] < ' ' || chars[i] == 0x7F) chars[i] = ' ';
            return new string(chars);
        }

        // ================================================================ queue log

        /// <summary>
        /// One row of the queue log per queue and per minute that has a message in it (QUEUE), one summary row per minute (SUMMARY: the messages
        /// and the poison messages of the whole server) and one row at each start of the transport service (START). The columns are read by name;
        /// an event id or a column this version does not know is counted as noise and named once in the collection log.
        /// </summary>
        long ParseQueueLog(ParseContext c)
        {
            var acc = AccOf(c);
            long offset = c.StartOffset;
            int iTime = -1, iEvent = -1, iQueue = -1, iDomain = -1, iCount = -1, iDeferred = -1, iData = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iTime = m.Index("Timestamp"); iEvent = m.Index("EventId"); iQueue = m.Index("QueueIdentity"); iDomain = m.Index("NextHopDomain");
                iCount = m.Index("MessageCount"); iDeferred = m.Index("DeferredMessageCount"); iData = m.Index("Data");
                NoteUnknownColumns(acc, c.Fields, QueueLogColumns);
            };
            if (c.Map.Load(c.Fields)) bind();
            // A file read again from its start (it became shorter) adds nothing that an earlier read of it already added.
            long floor = c.Result.Reset && c.Work != null && c.Work.State != null ? c.Work.State.LastMs : 0;
            long cutoff = OptionalLong("QueueCutoffMs");
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                offset = line.NextOffset;
                c.Result.Lines++;
                if (line.Length == 0) { Noise(c, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    Noise(c, "Header", 1);
                    continue;
                }
                if (iTime < 0 || iEvent < 0) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                long t;
                if (!c.Split.TryTime(iTime, out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                if (t <= floor) { Noise(c, "Already read", 1); continue; }
                if (t < cutoff) { Noise(c, "Older than retention", 1); continue; }
                string evt = (c.Split.GetRaw(iEvent) ?? "").Trim().ToUpperInvariant();
                if (evt == "SUMMARY")
                {
                    long total, poison;
                    if (!ReadSummary(c.Split.GetRaw(iData), out total, out poison)) { Noise(c, "Summary without a count", 1); continue; }
                    c.Result.Kept++;
                    if (total >= 0) acc.Add(t, QueueMetrics.Messages, total);
                    if (poison >= 0) acc.Add(t, QueueMetrics.Poison, poison);
                }
                else if (evt == "QUEUE")
                {
                    long count = c.Split.GetLong(iCount, long.MinValue), deferred = c.Split.GetLong(iDeferred, long.MinValue);
                    bool deferredGiven = deferred != long.MinValue;
                    if (count < 0 || count > QueueMetrics.MaxCount || (deferredGiven && (deferred < 0 || deferred > QueueMetrics.MaxCount))) { Noise(c, "Figure missing or out of range", 1); continue; }
                    c.Result.Kept++;
                    string queue = c.Split.GetRaw(iQueue) ?? "", domain = c.Split.GetRaw(iDomain) ?? "";
                    if (queue.EndsWith("\\Poison", StringComparison.OrdinalIgnoreCase)) continue;
                    if (queue.EndsWith("\\Submission", StringComparison.OrdinalIgnoreCase) || domain.Equals("Submission", StringComparison.OrdinalIgnoreCase)) { acc.Add(t, QueueMetrics.SubmissionQueue, count); continue; }
                    acc.Add(t, QueueMetrics.LargestQueue, count);
                    if (deferredGiven) acc.Add(t, QueueMetrics.LargestDeferredQueue, deferred);
                }
                else if (evt == "START")
                {
                    c.Result.Kept++;
                    acc.Starts.Add(t);
                }
                else
                {
                    string name = CleanText(evt, 40);
                    if (acc.UnknownEvents.Count < 8) acc.UnknownEvents.Add(name);
                    Noise(c, acc.UnknownEvents.Contains(name) ? "Unknown event id (" + name + ")" : "Unknown event id", 1);
                }
            }
            return offset;
        }

        /// <summary>The counts of the Data text of a SUMMARY row ("TotalMessageCount = 12; PoisonMessageCount = 0"); a figure that is absent is -1; false when neither is there.</summary>
        static bool ReadSummary(string data, out long total, out long poison)
        {
            total = -1; poison = -1;
            if (string.IsNullOrEmpty(data)) return false;
            foreach (string part in data.Split(';'))
            {
                int eq = part.IndexOf('=');
                if (eq <= 0) continue;
                string key = part.Substring(0, eq).Trim(), value = part.Substring(eq + 1).Trim();
                long number;
                if (!long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out number) || number > QueueMetrics.MaxCount) continue;
                if (key.Equals("TotalMessageCount", StringComparison.OrdinalIgnoreCase)) total = number;
                else if (key.Equals("PoisonMessageCount", StringComparison.OrdinalIgnoreCase)) poison = number;
            }
            return total >= 0 || poison >= 0;
        }

        // ================================================================ connectivity log

        /// <summary>
        /// One session of the connectivity log has a row "+" (its start, with the delivery type and the length of the queue of its next hop),
        /// rows ">" and "*" (the connection and a failover) and a row "-" (its end: messages, bytes and the reason of a failure in parentheses).
        /// Every counted row carries the next hop itself, so a session that spans two collections needs no state between them.
        /// </summary>
        long ParseConnectivity(ParseContext c)
        {
            var acc = AccOf(c);
            long offset = c.StartOffset;
            int iTime = -1, iSource = -1, iDestination = -1, iDirection = -1, iDescription = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iTime = m.Index("date-time", "Timestamp"); iSource = m.Index("source"); iDestination = m.Index("Destination"); iDirection = m.Index("direction");
                iDescription = m.Index("description");
                NoteUnknownColumns(acc, c.Fields, ConnectivityColumns);
            };
            if (c.Map.Load(c.Fields)) bind();
            long floor = c.Result.Reset && c.Work != null && c.Work.State != null ? c.Work.State.LastMs : 0;
            long cutoff = OptionalLong("QueueCutoffMs");
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                offset = line.NextOffset;
                c.Result.Lines++;
                if (line.Length == 0) { Noise(c, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    Noise(c, "Header", 1);
                    continue;
                }
                if (iTime < 0 || iSource < 0 || iDirection < 0) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                long t;
                if (!c.Split.TryTime(iTime, out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                if (t <= floor) { Noise(c, "Already read", 1); continue; }
                if (t < cutoff) { Noise(c, "Older than retention", 1); continue; }
                string source = (c.Split.GetRaw(iSource) ?? "").Trim(), direction = (c.Split.GetRaw(iDirection) ?? "").Trim(), description = c.Split.GetRaw(iDescription) ?? "";
                if (source.Equals("Transport", StringComparison.OrdinalIgnoreCase))
                {
                    if (description.StartsWith("service started", StringComparison.OrdinalIgnoreCase)) { c.Result.Kept++; acc.Starts.Add(t); }
                    else Noise(c, "Row not used", 1);
                    continue;
                }
                if (!source.Equals("SMTP", StringComparison.OrdinalIgnoreCase) || (direction != "+" && direction != "-" && direction != ">" && direction != "*" && direction != "<"))
                { Noise(c, "Unknown row", 1); continue; }
                if (direction != "+" && direction != "-") { Noise(c, "Row not used", 1); continue; }
                string hopText = CleanText((c.Split.GetRaw(iDestination) ?? "").Trim(), 200);
                if (string.IsNullOrEmpty(hopText)) { Noise(c, "No destination", 1); continue; }
                string hop = hopText.ToLowerInvariant();
                if (direction == "+")
                {
                    c.Result.Kept++;
                    var h = acc.HopOf(t, hop);
                    h.Sessions++;
                    long queue = ReadQueueLength(description);
                    if (queue >= 0) { if (queue > h.QueueMax) h.QueueMax = queue; h.QueueSum += queue; }
                }
                else
                {
                    long messages, bytes; bool failed;
                    if (!ReadSessionEnd(description, out messages, out bytes, out failed)) { Noise(c, "Unreadable line", 1); continue; }
                    c.Result.Kept++;
                    var h = acc.HopOf(t, hop);
                    h.Messages += messages; h.Bytes += bytes;
                    if (failed) h.Failed++;
                }
            }
            return offset;
        }

        /// <summary>The length of the queue of the next hop in the start row of a session ("...;QueueLength=TQ=3;AN=0;RN=2;."); -1 when the row gives none.</summary>
        static long ReadQueueLength(string description)
        {
            int at = description.IndexOf("QueueLength=", StringComparison.OrdinalIgnoreCase);
            if (at < 0) return -1;
            int p = description.IndexOf("TQ=", at, StringComparison.OrdinalIgnoreCase);
            if (p < 0) return -1;
            p += 3;
            int q = p;
            while (q < description.Length && description[q] >= '0' && description[q] <= '9') q++;
            long value;
            if (q == p || !long.TryParse(description.Substring(p, q - p), NumberStyles.None, CultureInfo.InvariantCulture, out value) || value > QueueMetrics.MaxCount) return -1;
            return value;
        }

        /// <summary>The end row of a session ("Messages: 3 Bytes: 182400 (Unable to connect)"): the counts, and whether a reason in parentheses ends it.</summary>
        static bool ReadSessionEnd(string description, out long messages, out long bytes, out bool failed)
        {
            messages = 0; bytes = 0; failed = false;
            int m = description.IndexOf("Messages:", StringComparison.OrdinalIgnoreCase), b = description.IndexOf("Bytes:", StringComparison.OrdinalIgnoreCase);
            if (m < 0 && b < 0) return false;
            if (m >= 0 && !ReadNumber(description, m + 9, out messages)) return false;
            if (b >= 0 && !ReadNumber(description, b + 6, out bytes)) return false;
            if (messages > 1000000000L || bytes > 1000000000000000L) return false;
            int open = description.IndexOf('(', Math.Max(m, b)), close = description.LastIndexOf(')');
            failed = open >= 0 && close > open && description.Substring(open + 1, close - open - 1).Trim().Length > 0;
            return true;
        }

        static bool ReadNumber(string text, int from, out long value)
        {
            int p = from;
            while (p < text.Length && text[p] == ' ') p++;
            int q = p;
            while (q < text.Length && text[q] >= '0' && text[q] <= '9') q++;
            value = 0;
            return q > p && long.TryParse(text.Substring(p, q - p), NumberStyles.None, CultureInfo.InvariantCulture, out value);
        }

        // ================================================================ performance log

        long ParsePerfLog(ParseContext c) { return c.StartOffset; }

        // ================================================================ apply

        void ApplyQueueLog(ApplyFile f, ParseContext c) { WriteTransport(f, c, QueueMetrics.SourceQueueLog, "queue log"); }

        void ApplyConnectivity(ApplyFile f, ParseContext c) { WriteTransport(f, c, QueueMetrics.SourceConnectivity, "connectivity log"); }

        void ApplyPerfLog(ApplyFile f, ParseContext c) { WriteTransport(f, c, QueueMetrics.SourcePerformanceLog, "performance log"); }

        const string UpsertFive = "INSERT INTO queue_stat_5m(bucket_ms,server,metric,source,n,sum,min,max) VALUES(@b,@s,@m,@src,@n,@sum,@min,@max) " +
            "ON CONFLICT(bucket_ms,server,metric,source) DO UPDATE SET n=n+excluded.n,sum=sum+excluded.sum,min=MIN(min,excluded.min),max=MAX(max,excluded.max);";
        const string UpsertHour = "INSERT INTO queue_stat_hour(hour_ms,server,metric,source,n,sum,min,max,hist) VALUES(@h,@s,@m,@src,@n,@sum,@min,@max,@hist) " +
            "ON CONFLICT(hour_ms,server,metric,source) DO UPDATE SET n=n+excluded.n,sum=sum+excluded.sum,min=MIN(min,excluded.min),max=MAX(max,excluded.max),hist=excluded.hist;";
        const string UpsertHop = "INSERT INTO queue_nexthop_hour(hour_ms,server,next_hop,sessions,failed,messages,bytes,queue_max,queue_sum) VALUES(@h,@s,@hop,@sessions,@failed,@messages,@bytes,@qmax,@qsum) " +
            "ON CONFLICT(hour_ms,server,next_hop) DO UPDATE SET sessions=COALESCE(sessions,0)+excluded.sessions,failed=COALESCE(failed,0)+excluded.failed,messages=COALESCE(messages,0)+excluded.messages," +
            "bytes=COALESCE(bytes,0)+excluded.bytes,queue_max=MAX(COALESCE(queue_max,0),COALESCE(excluded.queue_max,0)),queue_sum=COALESCE(queue_sum,0)+COALESCE(excluded.queue_sum,0);";

        readonly HashSet<string> _transportWarned = new HashSet<string>(StringComparer.Ordinal);

        /// <summary>Writes what a file added to the history, in the batch transaction of the apply thread; a missing log folder or a shape this version does not know never fails the run.</summary>
        void WriteTransport(ApplyFile f, ParseContext c, int source, string label)
        {
            TransportAcc acc;
            if (!TransportAccs.TryGetValue(c, out acc)) return;
            TransportAccs.Remove(c);
            var tx = _batch.Tx;
            string server = f.Server;
            long rows = 0;
            WarnTransportOnce(label, acc);
            if (acc.Five.Count > 0)
            {
                using (var seed = _store.Command("INSERT OR IGNORE INTO queue_metric(id,name) VALUES(@i,@n);", tx))
                {
                    var i = seed.Parameters.Add("@i", SqliteType.Integer); var n = seed.Parameters.Add("@n", SqliteType.Text);
                    foreach (var metric in QueueMetrics.MetricsOf(source)) { i.Value = (long)metric.Key; n.Value = metric.Value; seed.ExecuteNonQuery(); }
                }
                using (var five = _store.Command(UpsertFive, tx))
                {
                    var b = five.Parameters.Add("@b", SqliteType.Integer); var s = five.Parameters.Add("@s", SqliteType.Text); var m = five.Parameters.Add("@m", SqliteType.Integer);
                    var src = five.Parameters.Add("@src", SqliteType.Integer); var n = five.Parameters.Add("@n", SqliteType.Integer); var sum = five.Parameters.Add("@sum", SqliteType.Real);
                    var min = five.Parameters.Add("@min", SqliteType.Real); var max = five.Parameters.Add("@max", SqliteType.Real);
                    long detailCutoff = OptionalLong("QueueDetailCutoffMs");
                    s.Value = server; src.Value = (long)source;
                    foreach (var kv in acc.Five.OrderBy(x => x.Key.Item1).ThenBy(x => x.Key.Item2))
                    {
                        if (kv.Key.Item1 + Store.QueueBucketMs <= detailCutoff) continue;
                        b.Value = kv.Key.Item1; m.Value = (long)kv.Key.Item2; n.Value = kv.Value.N; sum.Value = kv.Value.Sum; min.Value = kv.Value.Min; max.Value = kv.Value.Max;
                        rows += five.ExecuteNonQuery();
                    }
                }
                using (var read = _store.Command("SELECT hist FROM queue_stat_hour WHERE hour_ms=@h AND server=@s AND metric=@m AND source=@src;", tx))
                using (var hour = _store.Command(UpsertHour, tx))
                {
                    var rh = read.Parameters.Add("@h", SqliteType.Integer); var rs = read.Parameters.Add("@s", SqliteType.Text); var rm = read.Parameters.Add("@m", SqliteType.Integer); var rsrc = read.Parameters.Add("@src", SqliteType.Integer);
                    var h = hour.Parameters.Add("@h", SqliteType.Integer); var s = hour.Parameters.Add("@s", SqliteType.Text); var m = hour.Parameters.Add("@m", SqliteType.Integer);
                    var src = hour.Parameters.Add("@src", SqliteType.Integer); var n = hour.Parameters.Add("@n", SqliteType.Integer); var sum = hour.Parameters.Add("@sum", SqliteType.Real);
                    var min = hour.Parameters.Add("@min", SqliteType.Real); var max = hour.Parameters.Add("@max", SqliteType.Real); var hist = hour.Parameters.Add("@hist", SqliteType.Blob);
                    rs.Value = s.Value = server; rsrc.Value = src.Value = (long)source;
                    foreach (var kv in acc.Hours.OrderBy(x => x.Key.Item1).ThenBy(x => x.Key.Item2))
                    {
                        rh.Value = h.Value = kv.Key.Item1; rm.Value = m.Value = (long)kv.Key.Item2;
                        var bins = (long[])kv.Value.Bins.Clone();
                        QueueHist.Decode(read.ExecuteScalar(), bins);
                        n.Value = kv.Value.Stat.N; sum.Value = kv.Value.Stat.Sum; min.Value = kv.Value.Stat.Min; max.Value = kv.Value.Stat.Max;
                        hist.Value = (object)QueueHist.Encode(bins) ?? DBNull.Value;
                        rows += hour.ExecuteNonQuery();
                    }
                }
            }
            if (acc.Starts.Count > 0)
                using (var start = _store.Command("INSERT OR IGNORE INTO transport_episode(server,kind,start_ms,end_ms,source,detail) VALUES(@s,'ServiceStart',@t,NULL,@src,NULL);", tx))
                {
                    var s = start.Parameters.Add("@s", SqliteType.Text); var t = start.Parameters.Add("@t", SqliteType.Integer); var src = start.Parameters.Add("@src", SqliteType.Integer);
                    s.Value = server; src.Value = (long)source;
                    foreach (long at in acc.Starts.OrderBy(x => x)) { t.Value = at; rows += start.ExecuteNonQuery(); }
                }
            if (acc.Hops.Count > 0) rows += WriteNextHops(tx, server, acc);
            f.Result.Stored += rows;
            _batch.Rows += rows;
        }

        long WriteNextHops(SqliteTransaction tx, string server, TransportAcc acc)
        {
            long rows = 0;
            using (var hop = _store.Command(UpsertHop, tx))
            {
                var h = hop.Parameters.Add("@h", SqliteType.Integer); var s = hop.Parameters.Add("@s", SqliteType.Text); var name = hop.Parameters.Add("@hop", SqliteType.Text);
                var sessions = hop.Parameters.Add("@sessions", SqliteType.Integer); var failed = hop.Parameters.Add("@failed", SqliteType.Integer); var messages = hop.Parameters.Add("@messages", SqliteType.Integer);
                var bytes = hop.Parameters.Add("@bytes", SqliteType.Integer); var qmax = hop.Parameters.Add("@qmax", SqliteType.Integer); var qsum = hop.Parameters.Add("@qsum", SqliteType.Integer);
                s.Value = server;
                foreach (var kv in acc.Hops.OrderBy(x => x.Key.Item1).ThenBy(x => x.Key.Item2, StringComparer.Ordinal))
                {
                    h.Value = kv.Key.Item1; name.Value = kv.Key.Item2; sessions.Value = kv.Value.Sessions; failed.Value = kv.Value.Failed; messages.Value = kv.Value.Messages;
                    bytes.Value = kv.Value.Bytes; qmax.Value = kv.Value.QueueMax; qsum.Value = kv.Value.QueueSum;
                    rows += hop.ExecuteNonQuery();
                }
            }
            foreach (long hour in acc.Hops.Keys.Select(k => k.Item1).Distinct().OrderBy(x => x)) FoldNextHops(tx, server, hour);
            return rows;
        }

        /// <summary>Keeps the busiest next hops of an hour and adds the others to the row OtherNextHop; the same hour fed by several files stays within the cap.</summary>
        void FoldNextHops(SqliteTransaction tx, string server, long hour)
        {
            long count;
            using (var c = _store.Command("SELECT COUNT(*) FROM queue_nexthop_hour WHERE hour_ms=@h AND server=@s AND next_hop<>@o;", tx))
            {
                c.Parameters.AddWithValue("@h", hour); c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@o", QueueMetrics.OtherNextHop);
                count = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            }
            if (count <= QueueMetrics.NextHopsPerHour) return;
            var extra = new List<string>();
            var total = new TransportAcc.Hop();
            using (var c = _store.Command("SELECT next_hop,COALESCE(sessions,0),COALESCE(failed,0),COALESCE(messages,0),COALESCE(bytes,0),COALESCE(queue_max,0),COALESCE(queue_sum,0) FROM queue_nexthop_hour " +
                "WHERE hour_ms=@h AND server=@s AND next_hop<>@o ORDER BY COALESCE(sessions,0) DESC, COALESCE(queue_max,0) DESC, next_hop LIMIT -1 OFFSET @k;", tx))
            {
                c.Parameters.AddWithValue("@h", hour); c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@o", QueueMetrics.OtherNextHop); c.Parameters.AddWithValue("@k", (long)QueueMetrics.NextHopsPerHour);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        extra.Add(r.GetString(0));
                        total.Sessions += r.GetInt64(1); total.Failed += r.GetInt64(2); total.Messages += r.GetInt64(3); total.Bytes += r.GetInt64(4);
                        total.QueueMax = Math.Max(total.QueueMax, r.GetInt64(5)); total.QueueSum += r.GetInt64(6);
                    }
            }
            using (var remove = _store.Command("DELETE FROM queue_nexthop_hour WHERE hour_ms=@h AND server=@s AND next_hop=@n;", tx))
            {
                var n = remove.Parameters.Add("@n", SqliteType.Text);
                remove.Parameters.AddWithValue("@h", hour); remove.Parameters.AddWithValue("@s", server);
                foreach (string name in extra) { n.Value = name; remove.ExecuteNonQuery(); }
            }
            using (var other = _store.Command(UpsertHop, tx))
            {
                other.Parameters.AddWithValue("@h", hour); other.Parameters.AddWithValue("@s", server); other.Parameters.AddWithValue("@hop", QueueMetrics.OtherNextHop);
                other.Parameters.AddWithValue("@sessions", total.Sessions); other.Parameters.AddWithValue("@failed", total.Failed); other.Parameters.AddWithValue("@messages", total.Messages);
                other.Parameters.AddWithValue("@bytes", total.Bytes); other.Parameters.AddWithValue("@qmax", total.QueueMax); other.Parameters.AddWithValue("@qsum", total.QueueSum);
                other.ExecuteNonQuery();
            }
        }

        /// <summary>One warning per collection for a column or an event id of a log that this version does not read.</summary>
        void WarnTransportOnce(string label, TransportAcc acc)
        {
            var run = _run;
            if (run == null) return;
            foreach (var pair in new[] { Tuple.Create("column", acc.UnknownColumns), Tuple.Create("event id", acc.UnknownEvents) })
            {
                if (pair.Item2.Count == 0) continue;
                string names = string.Join(", ", pair.Item2);
                if (!_transportWarned.Add(label + "\u0001" + pair.Item1 + "\u0001" + names)) continue;
                lock (run.Lock) run.LogLines.Add("WARN|The " + label + " has " + (pair.Item2.Count == 1 ? "a " : "") + pair.Item1 + (pair.Item2.Count == 1 ? "" : "s") + " that this version does not read (" + names + "): ignored.");
            }
        }
    }
}
