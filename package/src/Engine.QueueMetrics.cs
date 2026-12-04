// =============================================================================
//  Exchange Log Report - engine, the queue metrics and the histogram of the queue history
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
// =============================================================================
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
        // the source columns: 1 queue log, 2 performance log, 3 connectivity log, 4 estimate from the stored events, 5 performance counters
        public const int SourceQueueLog = 1, SourcePerformanceLog = 2, SourceConnectivity = 3, SourceEstimate = 4, SourceCounters = 5;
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

        /// <summary>
        /// The queue lengths of the performance counters of the collector set (counters 1 to 12 of the catalogue, in the order of the list of the performance log), and the metric each is stored
        /// under: the same metrics as the queue lengths of the performance log, under the source of the counters.
        /// </summary>
        public static readonly int[] CounterMetrics = { SubmissionQueue, Poison, Unreachable, InternalDeliveryQueue, ExternalDeliveryQueue, InternalLargestQueue, ExternalLargestQueue,
            RetryMailboxQueue, InternalRetryQueue, ExternalRetryQueue, RetryNonSmtpQueue, MessagesQueuedForDelivery };

        /// <summary>The metric a counter of the catalogue is stored under in the queue history; 0 for a counter that is not a queue length.</summary>
        public static int MetricOfCounter(int counter) { return counter >= 1 && counter <= CounterMetrics.Length ? CounterMetrics[counter - 1] : 0; }

        /// <summary>Whether a source gives the queue lengths of the transport service by counter (the performance log and the performance counters): its total is MessagesQueuedForDelivery, not Messages.</summary>
        public static bool IsCounterFamily(int source) { return source == SourcePerformanceLog || source == SourceCounters; }

        /// <summary>The metrics a source writes, as (id, name) pairs for queue_metric.</summary>
        public static IEnumerable<KeyValuePair<int, string>> MetricsOf(int source)
        {
            if (source == SourcePerformanceLog)
            {
                for (int i = 0; i < PerfLogMetrics.Length; i++) yield return new KeyValuePair<int, string>(PerfLogMetrics[i], PerfLogNames[i]);
                yield break;
            }
            if (source == SourceCounters)
            {
                foreach (int metric in CounterMetrics) yield return new KeyValuePair<int, string>(metric, PerfLogNames[Array.IndexOf(PerfLogMetrics, metric)]);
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
}
