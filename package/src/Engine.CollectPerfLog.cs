// =============================================================================
//  Exchange Log Report - engine, collection of the Exchange daily performance logs
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The performance log (kind PerfLog, Sources.PerformanceLog, off by default) is a binary file of a Windows data collector set. This engine does not
//  parse it and does not call the performance counter API: it starts relog.exe, the Windows tool, as a child process on ONE closed segment, with a
//  fixed list of sixteen counters (PerfLogCounters), and reads the CSV that relog writes in a work file of the protected temporary folder (Storage.TempFolder).
//
//    selection     only the closed segments of Exchange (file name pattern), oldest first, one at a time, after the text logs are committed;
//                  the segment being written is never read (a newer segment exists, or its size and last write have not changed since the last run)
//    child process path from the operating system folder, ArgumentList, no shell, fixed options, one absolute input path; the exit code decides
//                  (never the text); standard input closed, output drained and dropped; below-normal priority; killed with its tree at the time
//                  limit, when the work file passes its cap, or when the collection is cancelled
//    work file     perflog-<guid>.csv in the work folder of the options (Storage.TempFolder; the folder of the database when none), capped, always deleted, leftovers swept
//    reading       the columns are matched to the allow-list, the times are anchored on the creation time of the segment, nothing outside the
//                  window of the segment is kept, a short segment is partial, a segment is applied once
//
//  A segment that fails is tried once more at the next collection, then skipped. Rows go to queue_stat_5m and queue_stat_hour with source 2.
// =============================================================================
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace ExchangeLogReport
{
    public sealed partial class CollectorOptions
    {
        /// <summary>Time limit of one segment (relog is killed at it), in seconds.</summary>
        public double PerfLogSegmentSeconds = 600;
        /// <summary>Time allowance of all the segments of one collection, in seconds: a segment is started only while it is not used up.</summary>
        public double PerfLogRunSeconds = 300;
        /// <summary>A segment larger than this is never read (bytes).</summary>
        public long PerfLogMaxSegmentBytes = 6L * 1024 * 1024 * 1024;
        /// <summary>The work file of relog is stopped above this size (bytes).</summary>
        public long PerfLogWorkFileBytes = 64L * 1024 * 1024;
        /// <summary>Segments read per server and day of creation, at most.</summary>
        public int PerfLogSegmentsPerDay = 24;
        /// <summary>The folder of the work file; empty: the folder of the database. Created if missing; refused when it is a reparse point.</summary>
        public string PerfLogWorkFolder;
    }

    /// <summary>The sixteen counters read from a performance log, and the metric each one is stored under. A constant: no key extends it.</summary>
    internal static class PerfLogCounters
    {
        const string Queues = "\\MSExchangeTransport Queues(_total)\\";
        const string ThrottlingStart = "\\MSExchangeTransport ResourceThrottling(", ThrottlingEnd = ")\\Backpressure: Current Sustained Time in seconds";

        internal static readonly KeyValuePair<string, int>[] All =
        {
            new KeyValuePair<string, int>(Queues + "Submission Queue Length", QueueMetrics.SubmissionQueue),
            new KeyValuePair<string, int>(Queues + "Poison Queue Length", QueueMetrics.Poison),
            new KeyValuePair<string, int>(Queues + "Unreachable Queue Length", QueueMetrics.Unreachable),
            new KeyValuePair<string, int>(Queues + "Internal Aggregate Delivery Queue Length (All Internal Queues)", QueueMetrics.InternalDeliveryQueue),
            new KeyValuePair<string, int>(Queues + "External Aggregate Delivery Queue Length (All External Queues)", QueueMetrics.ExternalDeliveryQueue),
            new KeyValuePair<string, int>(Queues + "Internal Largest Delivery Queue Length", QueueMetrics.InternalLargestQueue),
            new KeyValuePair<string, int>(Queues + "External Largest Delivery Queue Length", QueueMetrics.ExternalLargestQueue),
            new KeyValuePair<string, int>(Queues + "Retry Mailbox Delivery Queue Length", QueueMetrics.RetryMailboxQueue),
            new KeyValuePair<string, int>(Queues + "Internal Retry Remote Delivery Queue Length", QueueMetrics.InternalRetryQueue),
            new KeyValuePair<string, int>(Queues + "External Retry Remote Delivery Queue Length", QueueMetrics.ExternalRetryQueue),
            new KeyValuePair<string, int>(Queues + "Retry Non-Smtp Delivery Queue Length", QueueMetrics.RetryNonSmtpQueue),
            new KeyValuePair<string, int>(Queues + "Messages Queued For Delivery", QueueMetrics.MessagesQueuedForDelivery),
            new KeyValuePair<string, int>(ThrottlingStart + "edgetransport" + ThrottlingEnd, QueueMetrics.BackPressureEdgeTransport),
            new KeyValuePair<string, int>(ThrottlingStart + "msexchangefrontendtransport" + ThrottlingEnd, QueueMetrics.BackPressureFrontEndTransport),
            new KeyValuePair<string, int>(ThrottlingStart + "msexchangedelivery" + ThrottlingEnd, QueueMetrics.BackPressureDelivery),
            new KeyValuePair<string, int>(ThrottlingStart + "msexchangesubmission" + ThrottlingEnd, QueueMetrics.BackPressureSubmission)
        };

        static readonly Dictionary<string, int> ByPath = All.ToDictionary(x => x.Key, x => x.Value, StringComparer.OrdinalIgnoreCase);

        /// <summary>The counter paths given to relog, in the order of the list.</summary>
        internal static string[] Paths { get { return All.Select(x => x.Key).ToArray(); } }

        /// <summary>The metric of a column of the CSV ("\\MACHINE\object(instance)\counter"): the machine name is dropped, the case is ignored; false for a column that is not in the list.</summary>
        internal static bool TryMetric(string column, out int metric)
        {
            metric = 0;
            if (column == null) return false;
            string path = column.Trim();
            if (path.StartsWith("\\\\", StringComparison.Ordinal))
            {
                int slash = path.IndexOf('\\', 2);
                if (slash < 0) return false;
                path = path.Substring(slash);
            }
            return ByPath.TryGetValue(path, out metric);
        }
    }

    /// <summary>What one start of relog gave.</summary>
    internal sealed class RelogOutcome
    {
        /// <summary>The status relog ends with when none of the selected counters is in the file (no output file): a segment written while the transport was not running.</summary>
        internal const int NoCounterExit = unchecked((int)0x800007D5);
        public bool Started, TimedOut, TooLarge, Cancelled;
        public int ExitCode = -1;
        public int StartError;
        public double Seconds;
        public bool Success { get { return Started && !TimedOut && !TooLarge && !Cancelled && ExitCode == 0; } }
        /// <summary>relog ended normally and found none of the selected counters: the segment holds nothing to keep (not a failure).</summary>
        public bool NoCounter { get { return Started && !TimedOut && !TooLarge && !Cancelled && ExitCode == NoCounterExit; } }

        /// <summary>The reason as text for the execution log: numbers in hexadecimal, never the text relog prints.</summary>
        public string Reason
        {
            get
            {
                if (!Started) return "relog.exe could not be started, error " + Hex(StartError);
                if (Cancelled) return "the collection was cancelled";
                if (TimedOut) return "the time limit was reached";
                if (TooLarge) return "the work file passed its size limit";
                return "relog.exe ended with exit code " + Hex(ExitCode);
            }
        }

        internal static string Hex(int code) { return "0x" + ((uint)code).ToString("X8", CultureInfo.InvariantCulture); }
    }

    /// <summary>
    /// relog.exe as a child process. The program comes from the system folder of the operating system (never the PATH, the environment or the
    /// configuration), the arguments are a list (no command line, no shell), the options are fixed and only two values vary: one absolute input
    /// path whose file name has the shape of the Exchange file, and the absolute output path of the work file.
    /// </summary>
    internal static class RelogProcess
    {
        /// <summary>Tests only (not reachable from the configuration): the program to start instead of relog.exe.</summary>
        internal static string ExecutableForTests;
        /// <summary>Starts attempted by this process (tests: nothing starts while the source is off).</summary>
        internal static int Starts;

        static readonly Regex SegmentName = new Regex("^ExchangeDiagnosticsDailyPerformanceLog_[0-9]{8}\\.blg\\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        /// <summary>The file name of a segment written by the Exchange collector set.</summary>
        internal static bool IsSegmentName(string name) { return name != null && SegmentName.IsMatch(name); }

        /// <summary>The path of relog.exe in the system folder of the operating system; null when the file is not there.</summary>
        internal static string Executable()
        {
            string path = ExecutableForTests ?? Path.Combine(Environment.SystemDirectory, "relog.exe");
            try { return !string.IsNullOrEmpty(path) && File.Exists(path) ? path : null; }
            catch (Exception) { return null; }
        }

        /// <summary>
        /// An absolute path that is a local path (X:\...) or a share (\\server\share\...), with no device prefix, no stream, no wildcard, no quote
        /// and no ".." part: relog also takes SQL data sources and options, and none of them can be written like this.
        /// </summary>
        internal static bool IsPlainAbsolutePath(string path)
        {
            if (string.IsNullOrEmpty(path) || path.Length > 1024) return false;
            bool drive = path.Length >= 3 && ((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) && path[1] == ':' && path[2] == '\\';
            bool share = path.Length > 3 && path[0] == '\\' && path[1] == '\\' && path[2] != '\\' && path[2] != '?' && path[2] != '.';
            if (!drive && !share) return false;
            for (int i = 0; i < path.Length; i++)
            {
                char ch = path[i];
                if (ch < ' ' || ch == '"' || ch == '*' || ch == '?' || ch == '<' || ch == '>' || ch == '|') return false;
                if (ch == ':' && !(drive && i == 1)) return false;
            }
            foreach (string part in path.Split('\\'))
                if (part == "..") return false;
            return true;
        }

        /// <summary>
        /// Converts the selected counters of one segment to a CSV. Never throws for a failure of the child: the outcome says what happened. The
        /// work file is not deleted here.
        /// </summary>
        internal static RelogOutcome Convert(string executable, string input, string output, double limitSeconds, long capBytes, CancellationToken token)
        {
            var outcome = new RelogOutcome();
            if (!IsPlainAbsolutePath(input) || !IsPlainAbsolutePath(output) || !IsSegmentName(Path.GetFileName(input))) { outcome.StartError = 0x57; return outcome; }
            var info = new ProcessStartInfo(executable)
            {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Environment.SystemDirectory,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
            };
            info.ArgumentList.Add(input);
            info.ArgumentList.Add("-c");
            foreach (string counter in PerfLogCounters.Paths) info.ArgumentList.Add(counter);
            info.ArgumentList.Add("-f"); info.ArgumentList.Add("csv");
            info.ArgumentList.Add("-o"); info.ArgumentList.Add(output);
            info.ArgumentList.Add("-y");
            Interlocked.Increment(ref Starts);
            var watch = Stopwatch.StartNew();
            using (var process = new Process { StartInfo = info })
            {
                try { process.Start(); }
                catch (Win32Exception error) { outcome.StartError = error.NativeErrorCode; return outcome; }
                catch (Exception) { outcome.StartError = 0x1F; return outcome; }
                outcome.Started = true;
                try { process.StandardInput.Close(); } catch (Exception) { }
                try { process.PriorityClass = ProcessPriorityClass.BelowNormal; } catch (Exception) { }
                // Both streams are read to the end and thrown away, in small pieces, so that the child never blocks on a full pipe.
                var drains = new[] { Drain(process.StandardOutput), Drain(process.StandardError) };
                try
                {
                    while (!process.WaitForExit(200))
                    {
                        if (token.IsCancellationRequested) { outcome.Cancelled = true; break; }
                        if (watch.Elapsed.TotalSeconds >= limitSeconds) { outcome.TimedOut = true; break; }
                        if (FileLength(output) > capBytes) { outcome.TooLarge = true; break; }
                    }
                    if (outcome.Cancelled || outcome.TimedOut || outcome.TooLarge) Kill(process);
                    else
                    {
                        process.WaitForExit();
                        outcome.ExitCode = process.ExitCode;
                        if (FileLength(output) > capBytes) outcome.TooLarge = true;
                    }
                }
                catch (Exception) { Kill(process); outcome.ExitCode = -1; }
                try { Task.WaitAll(drains, 5000); } catch (Exception) { }
            }
            outcome.Seconds = watch.Elapsed.TotalSeconds;
            return outcome;
        }

        static void Kill(Process process)
        {
            try { process.Kill(true); } catch (Exception) { }
            try { process.WaitForExit(10000); } catch (Exception) { }
        }

        static Task Drain(StreamReader reader)
        {
            return Task.Run(() =>
            {
                var buffer = new char[1024];
                try { while (reader.Read(buffer, 0, buffer.Length) > 0) { } } catch (Exception) { }
            });
        }

        static long FileLength(string path)
        {
            try { var info = new FileInfo(path); return info.Exists ? info.Length : 0; }
            catch (Exception) { return 0; }
        }
    }

    /// <summary>What the managed reader found in the CSV of one segment.</summary>
    internal sealed class PerfCsvResult
    {
        /// <summary>Rows kept (one per sample time), values kept, values refused (out of range), unreadable cells or rows, blank cells.</summary>
        public long Rows, Values, Refused, Noise, Blank;
        public long FirstMs, LastMs;
        /// <summary>The CSV stops before the end of the segment, or the reader gave up on a row: what was kept is true, the segment is incomplete.</summary>
        public bool Partial;
        /// <summary>Not null: the segment is not usable (the text is for the execution log).</summary>
        public string Problem;
        public int Counters;
    }

    /// <summary>The managed reader of the CSV relog writes: columns matched to the allow-list, times anchored on the creation time of the segment.</summary>
    internal static class PerfCsv
    {
        internal const int MaxColumns = 64, MaxRows = 100000, MaxLineBytes = 16384;
        /// <summary>A sample may lie this far after the last write of the segment (the file is written a little after the last sample).</summary>
        internal const long ToleranceMs = 10 * 60000L;
        /// <summary>Two samples more than this apart are not one continuous series.</summary>
        internal const long MaxGapMs = 15 * 60000L;
        /// <summary>
        /// The clock of a server is at most 12 hours behind UTC and its first sample is taken within one interval of the creation of the file: a first sample whose clock is
        /// further behind the creation time than this was taken before the file was created, so the creation time was moved forward.
        /// </summary>
        internal const long ZoneBehindMs = 12 * 3600000L + MaxGapMs;
        const long EpochTicks = 621355968000000000L;
        // A change of hour of the clock of the source moves the local time of the samples by one hour: tried after no shift.
        static readonly long[] HourShifts = { 0L, 3600000L, -3600000L };

        static readonly string[] TimeFormats = { "MM/dd/yyyy HH:mm:ss.fff", "MM/dd/yyyy HH:mm:ss", "M/d/yyyy H:mm:ss.fff", "M/d/yyyy H:mm:ss" };

        /// <summary>
        /// Reads the CSV into acc. The sample times of the CSV are the local clock of the SOURCE server when it wrote them (relog does not convert them),
        /// and the offset in the first line is the zone of the machine that ran relog: that offset is not used. The first sample is placed at the creation
        /// time of the segment file (UTC); each next sample is placed after the previous one by the difference of their two times (a difference that is
        /// not in 1 ms to 15 min is tried again with one hour more or less: the clock of the source changed hour), so neither the zone of the source,
        /// nor its daylight saving time, nor the zone of the collector matters. The segment is refused (nothing kept) only when the series is not
        /// consistent from its start: the step between the first two samples is not in 1 ms to 15 min. A sample after the last write of the segment (plus
        /// ToleranceMs), a later step that fits no hour shift (a gap of more than 15 minutes, or time going back), or too many rows ends the read and makes the
        /// segment partial, with the samples before it kept. The machine name of the column and anything outside the list are ignored. cutoffMs: older samples are counted and not kept (0: no cutoff).
        /// </summary>
        internal static PerfCsvResult Read(string path, long createdMs, long lastWriteMs, long cutoffMs, TransportAcc acc)
        {
            var result = new PerfCsvResult();
            if (createdMs > lastWriteMs) { result.Problem = "the creation time of the segment is after its last write"; return result; }
            var split = new FieldSplitter();
            int[] metricAt = null;
            long previousLocal = 0, previousUtc = 0;
            bool header = false, first = true;
            foreach (var line in LogReader.Lines(path, 0, null))
            {
                if (line.Oversized || line.Length > MaxLineBytes)
                {
                    if (!header) { result.Problem = "the first line is too long"; return result; }
                    result.Refused++; result.Partial = true;
                    continue;
                }
                if (line.Length == 0) continue;
                split.Split(line, ',');
                if (!header)
                {
                    string title = split.GetRaw(0) ?? "";
                    if (title.IndexOf("PDH-CSV", StringComparison.OrdinalIgnoreCase) < 0) { result.Problem = "the output has no performance CSV header"; return result; }
                    if (split.Count > MaxColumns + 1) { result.Problem = "the header has too many columns"; return result; }
                    metricAt = new int[split.Count];
                    var used = new HashSet<int>();
                    for (int i = 1; i < split.Count; i++)
                    {
                        int metric;
                        if (PerfLogCounters.TryMetric(split.GetRaw(i), out metric) && used.Add(metric)) { metricAt[i] = metric; result.Counters++; }
                    }
                    if (result.Counters == 0) { result.Problem = "none of the counters is in the output"; return result; }
                    header = true;
                    continue;
                }
                if (result.Rows >= MaxRows) { result.Partial = true; break; }
                long local;
                if (!TryTime(split.GetRaw(0), out local)) { result.Noise++; continue; }
                long utc;
                if (first)
                {
                    if (local - createdMs < -ZoneBehindMs) { result.Problem = "the creation time of the segment is after its first sample"; return result; }
                    utc = createdMs;
                    first = false;
                    result.FirstMs = utc;
                }
                else
                {
                    long delta = local - previousLocal;
                    if (delta == 0) { result.Noise++; continue; }
                    long step = 0;
                    foreach (long shift in HourShifts)
                    {
                        long candidate = delta + shift;
                        if (candidate > 0 && candidate <= MaxGapMs) { step = candidate; break; }
                    }
                    if (step == 0)
                    {
                        if (result.Rows < 2) { result.Problem = "the step between the first two samples is not in 1 ms to 15 minutes"; return result; }
                        result.Partial = true;
                        break;
                    }
                    utc = previousUtc + step;
                }
                previousLocal = local; previousUtc = utc;
                if (utc > lastWriteMs + ToleranceMs) { result.Partial = true; break; }
                result.Rows++;
                result.LastMs = utc;
                for (int i = 1; i < split.Count && i < metricAt.Length; i++)
                {
                    if (metricAt[i] == 0) continue;
                    string cell = split.GetRaw(i);
                    if (cell == null || cell.Trim().Length == 0) { result.Blank++; continue; }
                    double value;
                    if (!double.TryParse(cell, NumberStyles.Float, CultureInfo.InvariantCulture, out value) || double.IsNaN(value) || double.IsInfinity(value)) { result.Noise++; continue; }
                    if (value < 0 || value > QueueMetrics.MaxCount) { result.Refused++; continue; }
                    if (cutoffMs > 0 && utc < cutoffMs) { result.Noise++; continue; }
                    acc.Add(utc, metricAt[i], value);
                    result.Values++;
                }
            }
            if (result.Problem != null) return result;
            if (!header) { result.Problem = "the output is empty"; return result; }
            if (result.Rows == 0) { result.Problem = "the output has no sample"; return result; }
            if (result.Values == 0) { result.Problem = "the output has no value"; return result; }
            long interval = result.Rows > 1 ? (result.LastMs - result.FirstMs) / (result.Rows - 1) : 60000L;
            if (lastWriteMs - result.LastMs > Math.Max(5 * 60000L, 3 * interval)) result.Partial = true;
            return result;
        }

        static bool TryTime(string text, out long localMs)
        {
            localMs = 0;
            DateTime time;
            if (text == null || !DateTime.TryParseExact(text.Trim(), TimeFormats, CultureInfo.InvariantCulture, DateTimeStyles.None, out time)) return false;
            localMs = (time.Ticks - EpochTicks) / TimeSpan.TicksPerMillisecond;
            return true;
        }
    }

    public sealed partial class Collector
    {
        // The state of a segment, kept in the Fields text of its source_file row: the creation time (a file recreated under the same name is a new segment),
        // the tries that failed and whether what was read is partial or the segment is skipped.
        const string PerfStateTag = "perf1";
        const int PerfAttempts = 2;
        static readonly TimeSpan PerfStableAge = TimeSpan.FromMinutes(30);
        static readonly Regex PerfWorkRx = new Regex("^perflog-[0-9a-f]{32}\\.csv\\z", RegexOptions.CultureInvariant | RegexOptions.Compiled);

        sealed class PerfSegment
        {
            public SourceJob Job;
            public FileWork Work;
            public long CreatedMs, Length, LastWriteMs;
            public DateTime LastWriteUtc;
            public int Attempts;
            public string Skip;     // not null: never read, the state records why
        }

        static string PerfState(long created, int attempts, bool partial, string skip)
        {
            if (attempts == 0 && !partial && skip == null) return null;
            return PerfStateTag + ";created=" + created.ToString(CultureInfo.InvariantCulture) + ";attempts=" + attempts.ToString(CultureInfo.InvariantCulture) + (partial ? ";partial=1" : "") + (skip != null ? ";skip=" + skip : "");
        }

        /// <summary>The creation time and the failed tries recorded in the state of a segment (0 and 0 when there is none).</summary>
        static void PerfStateRead(string fields, out long created, out int attempts)
        {
            created = 0; attempts = 0;
            if (fields == null || !fields.StartsWith(PerfStateTag + ";", StringComparison.Ordinal)) return;
            foreach (string part in fields.Split(';'))
            {
                int eq = part.IndexOf('=');
                if (eq <= 0) continue;
                string key = part.Substring(0, eq), value = part.Substring(eq + 1);
                if (key == "created") long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out created);
                else if (key == "attempts") int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out attempts);
            }
        }

        void PerfNote(CollectionRun run, string level, string text)
        {
            lock (run.Lock) run.LogLines.Add(level + "|" + text);
        }

        void PerfNoteOnce(CollectionRun run, string level, string key, string text)
        {
            if (_transportWarned.Add(key)) PerfNote(run, level, text);
        }

        /// <summary>
        /// Reads the closed segments of the performance log folders planned by this collection (apply thread, after the text logs are committed).
        /// Each segment is its own transaction; a segment that fails never fails the collection.
        /// </summary>
        void RunPerformanceLogs(CollectionRun run, SourceJob[] all, CancellationToken token)
        {
            var jobs = all.Where(j => j.Kind == "PerfLog").ToList();
            if (jobs.Count == 0) return;
            var clock = Stopwatch.StartNew();
            try { ReadPerformanceLogs(run, jobs, token, clock); }
            finally
            {
                // A source with nothing to read or nothing left to read now still ends its row.
                lock (run.Lock)
                    foreach (var job in jobs)
                        if (!job.Done) { job.Done = true; run.FinishedJobs.Add(job); }
            }
        }

        void ReadPerformanceLogs(CollectionRun run, List<SourceJob> jobs, CancellationToken token, Stopwatch clock)
        {
            string executable = jobs.Any(j => j.Files.Count > 0) ? RelogProcess.Executable() : null;
            var candidates = new List<PerfSegment>();
            var observed = new List<PerfSegment>();
            foreach (var job in jobs)
            {
                if (job.Files.Count == 0) continue;
                var chosen = new List<FileWork>();
                var listing = ListSegments(job);
                foreach (var work in job.Files)
                {
                    if (!RelogProcess.IsSegmentName(work.Name)) continue;
                    if (!RelogProcess.IsPlainAbsolutePath(work.Path)) { PerfNoteOnce(run, "WARN", "perf-path\u0001" + work.Path, job.Server + " " + work.Name + ": the path of the performance log is not a plain absolute path: not read."); continue; }
                    var segment = Inspect(run, job, work);
                    if (segment == null) continue;
                    if (!IsClosed(segment, listing))
                    {
                        observed.Add(segment);
                        continue;
                    }
                    candidates.Add(segment);
                    chosen.Add(work);
                }
                job.Files.Clear();
                job.Files.AddRange(chosen);
            }
            if (observed.Count > 0) SaveObservations(run, observed);
            if (candidates.Count == 0) return;

            // The ceiling of segments per server and day, oldest first.
            var ordered = candidates.OrderBy(s => s.CreatedMs).ThenBy(s => s.Work.Name, StringComparer.OrdinalIgnoreCase).ToList();
            var perDay = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var read = new List<PerfSegment>();
            foreach (var segment in ordered)
            {
                string key = segment.Job.Server + "\u0001" + (segment.CreatedMs / 86400000L).ToString(CultureInfo.InvariantCulture);
                int n; perDay.TryGetValue(key, out n);
                perDay[key] = n + 1;
                if (segment.Skip == null && n >= Math.Max(1, _o.PerfLogSegmentsPerDay))
                {
                    segment.Job.Files.Remove(segment.Work);
                    PerfNoteOnce(run, "WARN", "perf-day\u0001" + key, segment.Job.Server + ": more than " + Math.Max(1, _o.PerfLogSegmentsPerDay).ToString(CultureInfo.InvariantCulture) + " performance log segments were created on one day: the others are not read.");
                    continue;
                }
                read.Add(segment);
            }

            // Segments that are never read cost nothing: their state is recorded first.
            foreach (var segment in read.Where(s => s.Skip != null))
            {
                PerfNote(run, "WARN", segment.Job.Server + " " + segment.Work.Name + ": the performance log segment is skipped (" + segment.Skip + ").");
                Finish(run, segment, segment.Length, PerfState(segment.CreatedMs, segment.Attempts, false, segment.Skip), null, null, true, 0);
            }
            var work2 = read.Where(s => s.Skip == null).ToList();
            if (work2.Count == 0) return;

            if (executable == null)
            {
                PerfNoteOnce(run, "WARN", "perf-relog", "relog.exe was not found in the system folder: the performance logs are not read.");
                foreach (var job in work2.Select(s => s.Job).Distinct()) lock (run.Lock) job.Errors++;
                return;
            }
            string folder = PerfWorkFolder(run);
            if (folder == null) return;
            SweepPerfWork(folder);
            long cap = Math.Max(1, _o.PerfLogWorkFileBytes);
            long cutoff = OptionalLong("QueueCutoffMs");
            int left = work2.Count;
            foreach (var segment in work2)
            {
                if (token.IsCancellationRequested) return;
                if (clock.Elapsed.TotalSeconds >= _o.PerfLogRunSeconds)
                {
                    PerfNote(run, "INFO", "The time allowance of the performance logs is used up: " + left.ToString(CultureInfo.InvariantCulture) + " segment(s) wait for the next collection.");
                    return;
                }
                if (!EnoughFreeSpace(folder, cap * 2))
                {
                    PerfNoteOnce(run, "WARN", "perf-space", "The performance logs are not read: the volume of the work folder has less than " + (cap * 2 / 1048576).ToString(CultureInfo.InvariantCulture)
                        + " MB free. That is twice the limit of the work file, which is watched every 200 ms and can be passed by what relog writes in that time: the free space of the volume is what bounds it, and it is checked before every segment.");
                    return;
                }
                left--;
                if (!ReadSegment(run, segment, executable, folder, cap, cutoff, token)) return;
            }
        }

        /// <summary>The segments of the folder of a job (name pattern only) with their creation times; null when the folder cannot be listed.</summary>
        static List<KeyValuePair<string, long>> ListSegments(SourceJob job)
        {
            try
            {
                var list = new List<KeyValuePair<string, long>>();
                foreach (var file in new DirectoryInfo(job.Folder).EnumerateFiles("*.blg"))
                    if (RelogProcess.IsSegmentName(file.Name)) list.Add(new KeyValuePair<string, long>(file.Name, new DateTimeOffset(file.CreationTimeUtc).ToUnixTimeMilliseconds()));
                return list;
            }
            catch (Exception) { return null; }
        }

        /// <summary>The size, times and state of a segment as they are now (the file is opened, as its size in a listing can lag); null when it cannot be opened now.</summary>
        PerfSegment Inspect(CollectionRun run, SourceJob job, FileWork work)
        {
            var segment = new PerfSegment { Job = job, Work = work };
            try
            {
                var info = new FileInfo(work.Path);
                using (var stream = new FileStream(work.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1, FileOptions.None)) segment.Length = stream.Length;
                info.Refresh();
                segment.CreatedMs = new DateTimeOffset(info.CreationTimeUtc).ToUnixTimeMilliseconds();
                segment.LastWriteUtc = info.LastWriteTimeUtc;
                segment.LastWriteMs = new DateTimeOffset(info.LastWriteTimeUtc).ToUnixTimeMilliseconds();
            }
            catch (Exception error)
            {
                PerfNoteOnce(run, "WARN", "perf-open\u0001" + job.Server + "\u0001" + error.GetType().Name, job.Server + " " + work.Name + ": the performance log cannot be opened (" + error.GetType().Name + "): not read.");
                return null;
            }
            long created; int attempts;
            PerfStateRead(work.State.Fields, out created, out attempts);
            segment.Attempts = created == segment.CreatedMs ? attempts : 0;
            if (segment.Length == 0) return null;
            if (segment.Length > Math.Max(1, _o.PerfLogMaxSegmentBytes)) segment.Skip = "larger than the size limit";
            else if (segment.CreatedMs > segment.LastWriteMs) segment.Skip = "created after its last write";
            return segment;
        }

        /// <summary>
        /// A segment is closed when a newer segment exists in its folder, or when it was seen with the same size and last write at an earlier collection
        /// and has not been written for 30 minutes (the service stopped). The segment being written is never read.
        /// </summary>
        bool IsClosed(PerfSegment segment, List<KeyValuePair<string, long>> listing)
        {
            if (listing != null)
                foreach (var other in listing)
                    if (other.Value > segment.CreatedMs || (other.Value == segment.CreatedMs && string.Compare(other.Key, segment.Work.Name, StringComparison.OrdinalIgnoreCase) > 0)) return true;
            var state = segment.Work.State;
            return state != null && state.Id > 0 && state.Size == segment.Length && state.LastWriteMs == segment.LastWriteMs && state.Size > 0
                && DateTime.UtcNow - segment.LastWriteUtc >= PerfStableAge;
        }

        /// <summary>Remembers the size and last write of the segments not read yet, so that the next collection can tell whether they are still written.</summary>
        void SaveObservations(CollectionRun run, List<PerfSegment> observed)
        {
            BeginBatch();
            foreach (var segment in observed)
            {
                var state = segment.Work.State;
                state.Offset = 0; state.Size = segment.Length; state.LastWriteMs = segment.LastWriteMs;
                state.Fields = PerfState(segment.CreatedMs, segment.Attempts, false, null);
                _store.SaveFile(state, _batch.Tx);
            }
            CommitBatch(run);
        }

        string PerfWorkFolder(CollectionRun run)
        {
            string folder = _o.PerfLogWorkFolder;
            try
            {
                if (string.IsNullOrWhiteSpace(folder)) folder = Path.GetDirectoryName(Path.GetFullPath(_store.FilePath));
                folder = Path.GetFullPath(folder);
                string link = RefusedParent(folder);
                if (link != null)
                {
                    PerfNoteOnce(run, "WARN", "perf-folder", "The performance logs are not read: a folder above the work folder is a link that is not accepted (" + link + ").");
                    return null;
                }
                if (EntryGuard.Stat(folder).Refused)
                {
                    PerfNoteOnce(run, "WARN", "perf-folder", "The performance logs are not read: the work folder is a reparse point (" + folder + ").");
                    return null;
                }
                Directory.CreateDirectory(folder);
                if ((new DirectoryInfo(folder).Attributes & FileAttributes.ReparsePoint) != 0)
                {
                    PerfNoteOnce(run, "WARN", "perf-folder", "The performance logs are not read: the work folder is a reparse point (" + folder + ").");
                    return null;
                }
                link = RefusedParent(folder);
                if (link != null)
                {
                    PerfNoteOnce(run, "WARN", "perf-folder", "The performance logs are not read: a folder above the work folder is a link that is not accepted (" + link + ").");
                    return null;
                }
                return folder;
            }
            catch (Exception error)
            {
                PerfNoteOnce(run, "WARN", "perf-folder", "The performance logs are not read: the work folder cannot be used (" + error.GetType().Name + ").");
                return null;
            }
        }

        /// <summary>The first folder above a folder, up to the root of its volume, that is a reparse point which the rule of the package refuses (EntryGuard); null when there is none.</summary>
        internal static string RefusedParent(string folder)
        {
            for (string cursor = Path.GetDirectoryName(folder); !string.IsNullOrEmpty(cursor); cursor = Path.GetDirectoryName(cursor))
                if (EntryGuard.Stat(cursor).Refused) return cursor;
            return null;
        }

        static void SweepPerfWork(string folder)
        {
            try
            {
                foreach (string file in Directory.EnumerateFiles(folder, "perflog-*.csv"))
                {
                    try { if (PerfWorkRx.IsMatch(Path.GetFileName(file)) && File.GetLastWriteTimeUtc(file) < DateTime.UtcNow.AddMinutes(-5)) File.Delete(file); }
                    catch (Exception) { }
                }
            }
            catch (Exception) { }
        }

        static bool EnoughFreeSpace(string folder, long bytes)
        {
            try
            {
                string root = Path.GetPathRoot(folder);
                if (string.IsNullOrEmpty(root) || root.StartsWith("\\\\", StringComparison.Ordinal)) return true;
                return new DriveInfo(root).AvailableFreeSpace >= bytes;
            }
            catch (Exception) { return true; }
        }

        /// <summary>
        /// One segment: relog, then the managed reader, then one transaction. false when the collection is cancelled (nothing is recorded for the
        /// segment). A failure of the segment is recorded and does not stop the next segments.
        /// </summary>
        bool ReadSegment(CollectionRun run, PerfSegment segment, string executable, string folder, long cap, long cutoff, CancellationToken token)
        {
            string workFile = Path.Combine(folder, "perflog-" + Guid.NewGuid().ToString("N") + ".csv");
            var watch = Stopwatch.StartNew();
            RelogOutcome outcome = null;
            PerfCsvResult csv = null;
            TransportAcc acc = null;
            string failure = null;
            bool noCounter = false;
            try
            {
                outcome = RelogProcess.Convert(executable, segment.Work.Path, workFile, Math.Max(0.001, _o.PerfLogSegmentSeconds), cap, token);
                if (outcome.Cancelled) return false;
                if (!outcome.Started)
                {
                    // relog.exe blocked or unusable is not a fault of the segment: nothing is recorded for it and the other segments are not tried.
                    PerfNoteOnce(run, "WARN", "perf-relog-start", "relog.exe could not be started (" + outcome.Reason + "): the performance logs are not read.");
                    lock (run.Lock) { segment.Job.Errors++; run.ErrorCount++; }
                    return false;
                }
                if (outcome.NoCounter) noCounter = true;
                else if (!outcome.Success) failure = outcome.Reason;
                else if (!File.Exists(workFile) || new FileInfo(workFile).Length == 0) failure = "relog.exe wrote no output";
                else
                {
                    acc = new TransportAcc();
                    csv = PerfCsv.Read(workFile, segment.CreatedMs, segment.LastWriteMs, cutoff, acc);
                    if (csv.Problem != null) failure = csv.Problem;
                }
            }
            catch (Exception error) { failure = "the segment could not be read (" + error.GetType().Name + ")"; }
            finally
            {
                try { if (File.Exists(workFile)) File.Delete(workFile); }
                catch (Exception error) { PerfNote(run, "WARN", "The work file of the performance log could not be deleted (" + error.GetType().Name + "): it is removed at the next collection."); }
            }
            if (token.IsCancellationRequested && failure != null) return false;
            string name = segment.Job.Server + " " + segment.Work.Name;
            string size = segment.Length.ToString(CultureInfo.InvariantCulture) + " bytes";
            if (failure != null)
            {
                int attempts = segment.Attempts + 1;
                bool skip = attempts >= PerfAttempts;
                PerfNote(run, "WARN", name + ": performance log not read (" + failure + "), " + size + ", " + watch.Elapsed.TotalSeconds.ToString("0.0", CultureInfo.InvariantCulture) + " s, try " + attempts.ToString(CultureInfo.InvariantCulture) + " of " + PerfAttempts.ToString(CultureInfo.InvariantCulture) + (skip ? ": skipped." : ": tried once more at the next collection."));
                Finish(run, segment, skip ? segment.Length : 0, PerfState(segment.CreatedMs, attempts, false, skip ? "failed" : null), null, null, true, watch.Elapsed.TotalSeconds);
                return true;
            }
            string exit = RelogOutcome.Hex(outcome.ExitCode);
            if (noCounter)
            {
                // None of the sixteen counters is in this segment (written while the transport was not running): nothing to keep, nothing wrong. Read once, never retried.
                PerfNote(run, "INFO", name + ": performance log has none of the counters it reads, nothing to keep, " + size + ", " + watch.Elapsed.TotalSeconds.ToString("0.0", CultureInfo.InvariantCulture) + " s, exit code " + exit + ".");
                Finish(run, segment, segment.Length, PerfState(segment.CreatedMs, segment.Attempts, false, null), null, null, false, watch.Elapsed.TotalSeconds);
                return true;
            }
            PerfNote(run, csv.Partial ? "WARN" : "INFO", name + ": performance log read" + (csv.Partial ? " partially (the segment is shorter than its file times say, or ended early)" : "") + ", " + size + ", " + watch.Elapsed.TotalSeconds.ToString("0.0", CultureInfo.InvariantCulture)
                + " s, exit code " + exit + ", " + csv.Values.ToString(CultureInfo.InvariantCulture) + " value(s) in " + csv.Rows.ToString(CultureInfo.InvariantCulture) + " sample(s), " + csv.Counters.ToString(CultureInfo.InvariantCulture) + " of "
                + PerfLogCounters.All.Length.ToString(CultureInfo.InvariantCulture) + " counters present" + (csv.Refused + csv.Noise > 0 ? ", " + (csv.Refused + csv.Noise).ToString(CultureInfo.InvariantCulture) + " cell(s) ignored" : "") + ".");
            Finish(run, segment, segment.Length, PerfState(segment.CreatedMs, segment.Attempts, csv.Partial, null), acc, csv, false, watch.Elapsed.TotalSeconds);
            return true;
        }

        /// <summary>Applies the outcome of a segment in a transaction of its own: its buckets, its state and the counts of its source.</summary>
        void Finish(CollectionRun run, PerfSegment segment, long newOffset, string fields, TransportAcc acc, PerfCsvResult csv, bool failed, double seconds)
        {
            var work = segment.Work;
            work.Length = segment.Length;
            work.LastWriteUtc = segment.LastWriteUtc;
            var job = segment.Job;
            var result = new FileResult { Server = job.Server, Kind = job.Kind, Path = work.Path, Seconds = seconds };
            if (csv != null)
            {
                result.Lines = csv.Rows; result.Kept = csv.Values; result.Noise = csv.Noise + csv.Refused;
                result.FirstMs = csv.FirstMs; result.LastMs = csv.LastMs;
            }
            if (!failed) result.BytesRead = segment.Length;
            var context = new ParseContext("PerfLog", 0) { Work = work, Result = result, Server = job.Server, Role = job.Role, Path = work.Path };
            if (acc != null) { TransportAccs.Remove(context); TransportAccs.Add(context, acc); }
            double now = run.Clock.Elapsed.TotalSeconds;
            var parsed = new ParsedFile { Work = work, Result = result, Context = context, StartOffset = 0, NewOffset = newOffset, Fields = fields, Started = now, Ended = now };
            BeginBatch();
            Apply(parsed, run);
            CommitBatch(run);
            if (failed)
                lock (run.Lock) { job.FilesRead--; job.Errors++; run.ErrorCount++; }
        }
    }
}
