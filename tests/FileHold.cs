using System;
using System.IO;
using System.Threading;

namespace ElrTest
{
    // A scanner: keeps a file open without delete sharing, from the moment it is created until holdMs after the file is first written.
    public sealed class TimedHold : IDisposable
    {
        readonly FileSystemWatcher _watch;
        readonly int _holdMs;
        readonly object _gate = new object();
        FileStream _held;
        Timer _timer;
        public bool Released { get; private set; }

        public TimedHold(string path, int holdMs)
        {
            _holdMs = holdMs;
            _held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            _watch = new FileSystemWatcher(Path.GetDirectoryName(path), Path.GetFileName(path)) { NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size };
            _watch.Changed += delegate
            {
                lock (_gate) { if (_timer == null) _timer = new Timer(delegate { Release(); }, null, _holdMs, Timeout.Infinite); }
            };
            _watch.EnableRaisingEvents = true;
        }

        void Release()
        {
            lock (_gate) { if (_held != null) { _held.Dispose(); _held = null; Released = true; } }
        }

        public void Dispose()
        {
            _watch.Dispose();
            lock (_gate) { if (_timer != null) { _timer.Dispose(); _timer = null; } if (_held != null) { _held.Dispose(); _held = null; } }
        }
    }

    // A scanner on the work file of a report: keeps the file open without delete sharing from its creation until holdMs after the page of the
    // report is renamed to its name, which is when the work file is deleted.
    public sealed class ScratchHold : IDisposable
    {
        readonly FileSystemWatcher _scratch, _reports;
        readonly int _holdMs;
        readonly object _gate = new object();
        FileStream _held;
        Timer _timer;
        public bool Opened { get; private set; }
        public bool Released { get; private set; }
        public DateTime PageAt { get; private set; }

        public ScratchHold(string scratchFolder, string reportsFolder, int holdMs)
        {
            _holdMs = holdMs;
            _scratch = new FileSystemWatcher(scratchFolder, ".report-*.tmp") { NotifyFilter = NotifyFilters.FileName };
            _scratch.Created += (s, e) =>
            {
                lock (_gate)
                {
                    if (_held != null || Opened) return;
                    try { _held = new FileStream(e.FullPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite); Opened = true; } catch (IOException) { }
                }
            };
            _reports = new FileSystemWatcher(reportsFolder, "*.html") { IncludeSubdirectories = true, NotifyFilter = NotifyFilters.FileName };
            _reports.Renamed += (s, e) =>
            {
                lock (_gate)
                {
                    if (_timer != null) return;
                    PageAt = DateTime.UtcNow;
                    _timer = new Timer(delegate { Release(); }, null, _holdMs, Timeout.Infinite);
                }
            };
            _scratch.EnableRaisingEvents = true;
            _reports.EnableRaisingEvents = true;
        }

        void Release()
        {
            lock (_gate) { if (_held != null) { _held.Dispose(); _held = null; Released = true; } }
        }

        public void Dispose()
        {
            _scratch.Dispose(); _reports.Dispose();
            lock (_gate) { if (_timer != null) { _timer.Dispose(); _timer = null; } if (_held != null) { _held.Dispose(); _held = null; } }
        }
    }
}