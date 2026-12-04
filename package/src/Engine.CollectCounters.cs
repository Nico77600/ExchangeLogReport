// =============================================================================
//  Exchange Log Report - engine, collection of the performance counters
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The counter files of the collector set of an Exchange server (Engine.CounterCatalogue.cs says which counters and where the folder is) are read here as
//  text, over the administrative share ADMIN$ of the server. Nothing is started on the server and nothing is called on it: a folder is listed, the owner and
//  the permissions of a folder are read like an attribute of a file, and files are read. No native parser, no relog.exe, no performance counter call.
//  When the header is not written in English, the two counter name tables of the server (System32\perfc009.dat and the table of its language, on the same
//  share) are read as data and translate the names of the header to the English ones of the list.
//
//    folders       the owner and the access list of the folder of the runs and of each run folder to read are judged by security identifier before anything is
//                  read: owner SYSTEM or Administrators, no write entry for another account; the verdict of a folder is asked once
//    names         the object and counter names of the header are translated through the name tables of the server (data only, capped, nothing executed); an
//                  English header is never translated and reads no table
//    reader        one pass over each file in bytes, no string and no array per sample; the columns of the header are matched to the constant list (the
//                  machine name is dropped, an unknown column is ignored and never stored or logged), the instances to the rule of their counter; the last
//                  field of the header is the description of the set and every row has one more field; the first field gives the offset of the zone only;
//                  numbers by the invariant culture, finite, inside the range of the counter; "no value" is no sample
//    time          UTC = the time of a sample + the offset of the header; a step of an hour inside a file (change of local time) is followed; a time that is
//                  not after the sample before, in the future, or outside the life of the file is refused
//    hours         one open hour at a time: an hour is applied when a sample of a later hour is read or the file is closed (a newer run exists, or the
//                  file has not changed for 30 minutes); the position, the rows and the state of the file are one transaction, so a file is never counted
//                  twice, and no sample at or before the newest one applied for the server is applied again
//    storage       perf_stat_hour (every hour: one row for the server and each counter, the instances folded by the Rollup rule of the counter in the
//                  catalogue), perf_detail_hour (the databases above a threshold or among the worst of the hour, for the counters of the catalogue that
//                  keep them), perf_minute (the 60 samples of a series whose hour is near or over its threshold, with its instance), perf_instance (dictionary, capped)
//    caps          every cap is a named constant of CounterLimits; beyond it the rest is skipped, one warning names the cap and the state of the file records it
//
//  Run after the text logs are committed (Invoke-ExlCounterCollection), within a time allowance. A failure of a server is a warning and never stops
//  the others.
// =============================================================================
using System;
using System.Buffers;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The caps of the collection of the counters. The constants are the values of the product; an instance can carry lower ones (tests).</summary>
    public sealed class CounterLimits
    {
        /// <summary>Bytes of one file that are read (the rest is skipped); bytes of all the files of a server in one collection.</summary>
        public const long FileBytes = 8L * 1024 * 1024, ServerBytes = 64L * 1024 * 1024;
        /// <summary>The header line, a line of samples (a longer one is refused), the columns of the header (the others are ignored).</summary>
        public const int HeaderBytes = 128 * 1024, LineBytes = 64 * 1024, Columns = 4000;
        /// <summary>Rows of samples of one file (a run of an hour has 60); the rest is skipped.</summary>
        public const int RowsPerFile = 120;
        /// <summary>Instances kept of one counter, distinct instance names kept for a server, series of one file.</summary>
        public const int InstancesPerCounter = 300, InstancesPerServer = 600, SeriesPerFile = 1500;
        /// <summary>Files of a server read in one collection (the newest ones), and the run folders listed.</summary>
        public const int FilesPerServer = 96, FoldersListed = 400;
        /// <summary>The name tables of a server: bytes of one file, pairs (index and name) of one file, characters of one name; the entries of the folder looked at to find the files of the languages, and the files tried as the language of a header.</summary>
        public const long TableBytes = 4L * 1024 * 1024;
        public const int TablePairs = 60000, TableNameChars = 256, TableFilesListed = 32, TableFilesTried = 8;
        /// <summary>Servers whose translation is kept in memory, and folders whose verdict on the permissions is kept.</summary>
        public const int CachedServers = 256, CachedVerdicts = 4096;
        /// <summary>Time allowance of a collection of the counters, in seconds, counted from the end of the text logs.</summary>
        public const double RunSeconds = 120;
        /// <summary>Rows of perf_minute of one server and hour, and of one server and day.</summary>
        public const int MinuteRowsPerHour = 24, MinuteRowsPerDay = 200;
        /// <summary>Names the dictionary of the instances may hold, and the new names one server may add in a collection.</summary>
        public const int InstanceNames = 20000, NewInstanceNamesPerServer = 100;
        /// <summary>A sample may be this far after the clock of the collecting machine, or after the last write of its file (clocks, delays of the share), and a file is closed after this long without a change.</summary>
        public const long FutureToleranceMs = 10 * 60000L, StableMs = 30 * 60000L;
        /// <summary>Two samples more than this apart are a gap, not a step of the clock.</summary>
        public const long MaxStepMs = 15 * 60000L;
        /// <summary>The run folders the collector set keeps (the data manager of Windows deletes the older ones): the number of CounterSetDefinition.MaxFolders, which a collection does not compile. A file of an older folder is given up.</summary>
        public const int RetainedRuns = 72;
        /// <summary>Collections that may find no column to translate in the header of a closed file (the name tables could not be used) before the file is given up.</summary>
        public const int HeaderTries = 24;
        /// <summary>Seconds that reading and parsing the name tables of one server may take in one collection, inside the time allowance of the collection.</summary>
        public const double TableSeconds = 20;

        public long MaxFileBytes = FileBytes, MaxServerBytes = ServerBytes;
        public int MaxHeaderBytes = HeaderBytes, MaxLineBytes = LineBytes, MaxColumns = Columns, MaxRowsPerFile = RowsPerFile;
        public int MaxInstancesPerCounter = InstancesPerCounter, MaxInstancesPerServer = InstancesPerServer, MaxSeriesPerFile = SeriesPerFile;
        public int MaxFilesPerServer = FilesPerServer, MaxFoldersListed = FoldersListed;
        public long MaxTableBytes = TableBytes;
        public int MaxTablePairs = TablePairs, MaxTableNameChars = TableNameChars, MaxTableFilesListed = TableFilesListed, MaxTableFilesTried = TableFilesTried;
        public double MaxRunSeconds = RunSeconds;
        public int MaxMinuteRowsPerHour = MinuteRowsPerHour, MaxMinuteRowsPerDay = MinuteRowsPerDay;
        public int MaxInstanceNames = InstanceNames, MaxNewInstanceNamesPerServer = NewInstanceNamesPerServer;
        public long FutureMs = FutureToleranceMs, StableAfterMs = StableMs;
        public int MaxHeaderTries = HeaderTries, MaxRetainedRuns = RetainedRuns;
        public double MaxTableSeconds = TableSeconds;
    }

    /// <summary>One server to read.</summary>
    public sealed class CounterRequest
    {
        /// <summary>The configured name of the server (never the machine name of a header).</summary>
        public string Server;
        /// <summary>Mailbox or Edge.</summary>
        public string Role = "Mailbox";
        /// <summary>The counters of the databases (store, database and replication objects) are read (Sources.PerformanceCounterDatabases).</summary>
        public bool Databases = true;
        /// <summary>Tests only: the folder of the runs instead of the one built from the name of the server.</summary>
        public string RootForTests;
        /// <summary>Tests only: the folder of the name tables instead of the one built from the name of the server; with none, no table is read.</summary>
        public string TablesForTests;
        /// <summary>Tests only: the descriptor (owner and access list, as SDDL) of a folder by its path, instead of the one read from the share; the empty path stands for every folder that is not listed, and a folder that is neither has no descriptor. With none, the permissions of a folder of the tests are not judged.</summary>
        public Dictionary<string, string> SecurityForTests;
        public CounterLimits Limits = new CounterLimits();
        /// <summary>Queue lengths older than QueueCutoffMs are not stored, and the five-minute queue figures older than QueueDetailCutoffMs are left out (the retention of the queue history; 0: no cutoff).</summary>
        public long QueueCutoffMs, QueueDetailCutoffMs;
    }

    /// <summary>What one server gave.</summary>
    public sealed class CounterServerResult
    {
        public string Server;
        public bool FolderFound, Refused;
        public int FilesRead, Hours;
        public long Rows, Values, Dropped;
        /// <summary>The newest sample seen (UTC milliseconds), 0 when there is none.</summary>
        public long NewestMs;
        public bool ExchangeMissing, TimeUp, Failed;
        /// <summary>What the newest file read says about the planned counters that have no column ("" when none lacks, null when no file was read); the table of names that translated its header.</summary>
        public string Gap, Table;
        /// <summary>How the newest file read was read: the name tables that translated its header, and how many of its columns matched planned counters (Names is null when no file was read).</summary>
        public string Names;
        public int Matched, Columns;
        /// <summary>What the permissions of the folders were: the sentence for the log, "" when they were not judged.</summary>
        public string Permissions = "";
    }

    /// <summary>What a collection of the counters did: one line of the log file per message ("INFO|text" or "WARN|text").</summary>
    public sealed class CounterRun
    {
        public readonly List<string> Messages = new List<string>();
        public readonly List<CounterServerResult> Servers = new List<CounterServerResult>();
        public int Asked;
        public bool TimeUp;
        public double Seconds;
        public int Warnings;
    }

    /// <summary>The state of the file of a run (the text of source_file.fields): what identifies the file and what is final.</summary>
    internal sealed class CounterFileInfo
    {
        const string Tag = "ctr1";
        public long Created, FolderCreated, Shift;
        public string Header = "";
        public bool Final;
        /// <summary>The permissions of the file were judged (for the file with this creation time).</summary>
        public bool Judged;
        /// <summary>The collections that read the header of the closed file and found no column to translate.</summary>
        public int Tries;
        public string Cap = "";

        public string Text()
        {
            return Tag + ";created=" + Created.ToString(CultureInfo.InvariantCulture) + ";dir=" + FolderCreated.ToString(CultureInfo.InvariantCulture) + ";hdr=" + Header +
                (Shift != 0 ? ";shift=" + Shift.ToString(CultureInfo.InvariantCulture) : "") + (Final ? ";fin=1" : "") + (Judged ? ";acl=1" : "") +
                (Tries != 0 ? ";try=" + Tries.ToString(CultureInfo.InvariantCulture) : "") + (Cap.Length > 0 ? ";cap=" + Cap : "");
        }

        public static CounterFileInfo Parse(string text)
        {
            var info = new CounterFileInfo();
            if (text == null || !text.StartsWith(Tag + ";", StringComparison.Ordinal)) return info;
            foreach (string part in text.Split(';'))
            {
                int eq = part.IndexOf('=');
                if (eq <= 0) continue;
                string key = part.Substring(0, eq), value = part.Substring(eq + 1);
                long number;
                if (key == "created" && long.TryParse(value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out number)) info.Created = number;
                else if (key == "dir" && long.TryParse(value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out number)) info.FolderCreated = number;
                else if (key == "shift" && long.TryParse(value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out number)) info.Shift = number;
                else if (key == "hdr" && value.Length <= 16) info.Header = value;
                else if (key == "fin") info.Final = value == "1";
                else if (key == "acl") info.Judged = value == "1";
                else if (key == "try" && long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out number) && number <= 1000) info.Tries = (int)number;
                else if (key == "cap" && value.Length <= 24) info.Cap = value;
            }
            return info;
        }
    }

    /// <summary>The attributes of a path read from its directory entry, without opening it (no cloud placeholder is downloaded).</summary>
    internal sealed class EntryInfo
    {
        public bool Exists, Directory, Refused;
        public long Length, CreatedMs, LastWriteMs;
        public uint Tag;
    }

    /// <summary>
    /// The rule for reparse points, the one of the package: a tag that redirects (the name-surrogate bit: symbolic link, junction, mount point) is refused, and so is every tag
    /// that is not one of the three Microsoft types that do not redirect (OneDrive files, data deduplication, WOF). The tag is read from the directory entry with FindFirstFileW.
    /// </summary>
    internal static class EntryGuard
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FindData
        {
            public uint Attributes, CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, WrittenLow, WrittenHigh, SizeHigh, SizeLow, Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Alternate;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileW(string fileName, out FindData data);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool FindClose(IntPtr handle);

        const uint DirectoryAttribute = 0x10, ReparseAttribute = 0x400;
        const long FileTimeEpoch = 116444736000000000L;

        /// <summary>Whether a reparse tag may be followed.</summary>
        internal static bool TagAllowed(uint tag)
        {
            if ((tag & 0x20000000u) != 0) return false;
            return (tag & 0xFFFF0FFFu) == 0x9000001Au || tag == 0x80000013u || tag == 0x80000017u;
        }

        static long Milliseconds(uint high, uint low) { return ((((long)high << 32) | low) - FileTimeEpoch) / 10000L; }

        /// <summary>The entry at a path: whether it exists, is a directory, its size and times, and whether it is a reparse point that the rule refuses.</summary>
        internal static EntryInfo Stat(string path)
        {
            var info = new EntryInfo();
            string full;
            try { full = Path.GetFullPath(path); } catch (Exception) { info.Refused = true; return info; }
            full = full.StartsWith("\\\\?\\", StringComparison.Ordinal) ? full : full.StartsWith("\\\\", StringComparison.Ordinal) ? "\\\\?\\UNC\\" + full.Substring(2) : "\\\\?\\" + full;
            FindData data;
            IntPtr handle = FindFirstFileW(full, out data);
            if (handle == new IntPtr(-1)) return info;
            FindClose(handle);
            info.Exists = true;
            info.Directory = (data.Attributes & DirectoryAttribute) != 0;
            info.Length = ((long)data.SizeHigh << 32) | data.SizeLow;
            info.CreatedMs = Milliseconds(data.CreatedHigh, data.CreatedLow);
            info.LastWriteMs = Milliseconds(data.WrittenHigh, data.WrittenLow);
            if ((data.Attributes & ReparseAttribute) != 0)
            {
                info.Tag = data.Reserved0;
                info.Refused = !TagAllowed(data.Reserved0);
            }
            return info;
        }
    }

    /// <summary>
    /// The permissions of a folder of the counters, judged from its security descriptor by security identifier alone (no name is looked up and no service is called: the descriptor is
    /// read from the folder through the share, like its content). The owner is SYSTEM or Administrators, and no entry for another account (TrustedInstaller excepted) allows a right that
    /// writes, deletes or changes the permissions. A read entry for any account, Performance Log Users included, is allowed. The verdict of a folder is kept for the life of the process.
    /// The same rule judges a counter file, and a name table (which TrustedInstaller may own as well). Only the entries that allow are read: an entry that denies can only take a right away
    /// from the accounts it names, so the allow entries are an upper bound of who can write, and a deny entry never makes a descriptor less safe than its allow entries say.
    /// </summary>
    internal static class CounterFolderGuard
    {
        static readonly SecurityIdentifier LocalSystem = new SecurityIdentifier("S-1-5-18");
        static readonly SecurityIdentifier Administrators = new SecurityIdentifier("S-1-5-32-544");
        static readonly SecurityIdentifier TrustedInstaller = new SecurityIdentifier("S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464");

        /// <summary>The rights that change a folder or what is in it: write data or add a file, append data or add a folder, write extended attributes, delete a child, write attributes, delete, change the permissions, take the ownership, write the audit list, and the generic and maximum-allowed forms.</summary>
        const int WriteRights = 0x2 | 0x4 | 0x10 | 0x40 | 0x100 | 0x10000 | 0x40000 | 0x80000 | 0x1000000 | 0x2000000 | 0x10000000 | 0x40000000;

        /// <summary>Tests: descriptors read by this process.</summary>
        internal static int Queries;
        static readonly ConcurrentDictionary<string, string> Verdicts = new ConcurrentDictionary<string, string>(StringComparer.Ordinal);

        /// <summary>Tests: forgets the verdicts that are kept.</summary>
        internal static void Forget() { Verdicts.Clear(); }

        /// <summary>The owner and the access list of a folder as SDDL, read through its path.</summary>
        internal static string ReadDescriptor(string path)
        {
            var sections = AccessControlSections.Access | AccessControlSections.Owner;
            return new DirectoryInfo(path).GetAccessControl(sections).GetSecurityDescriptorSddlForm(sections);
        }

        /// <summary>The owner and the access list of a file as SDDL, read through its path.</summary>
        internal static string ReadFileDescriptor(string path)
        {
            var sections = AccessControlSections.Access | AccessControlSections.Owner;
            return new FileInfo(path).GetAccessControl(sections).GetSecurityDescriptorSddlForm(sections);
        }

        /// <summary>Why a descriptor is refused: "owner", "entry:" followed by the identifier that may write, "list" (no access list: everyone may write), "unreadable". null when it is accepted.</summary>
        internal static string Judge(string descriptor) { return Examine(descriptor, false); }

        /// <summary>The same rule for a name table, which TrustedInstaller owns by default.</summary>
        internal static string JudgeTable(string descriptor) { return Examine(descriptor, true); }

        static string Examine(string descriptor, bool trustedInstallerMayOwn)
        {
            RawSecurityDescriptor parsed;
            try { parsed = new RawSecurityDescriptor(descriptor ?? ""); }
            catch (Exception) { return "unreadable"; }
            var owner = parsed.Owner;
            if (owner == null || !(owner.Equals(LocalSystem) || owner.Equals(Administrators) || (trustedInstallerMayOwn && owner.Equals(TrustedInstaller)))) return "owner";
            var list = parsed.DiscretionaryAcl;
            if (list == null) return "list";
            foreach (GenericAce ace in list)
            {
                var qualified = ace as QualifiedAce;
                if (qualified == null) return "unreadable";
                if (qualified.AceQualifier != AceQualifier.AccessAllowed) continue;
                var who = qualified.SecurityIdentifier;
                if (who == null) return "unreadable";
                if (who.Equals(LocalSystem) || who.Equals(Administrators) || who.Equals(TrustedInstaller)) continue;
                if ((qualified.AccessMask & WriteRights) != 0) return "entry:" + who.Value;
            }
            return null;
        }

        static string Cached(string key, string path, Func<string, string> read, Func<string, string> judge)
        {
            string known;
            if (Verdicts.TryGetValue(key, out known)) return known.Length == 0 ? null : known;
            string why;
            try { Interlocked.Increment(ref Queries); why = judge(read(path)); }
            catch (Exception) { return "unreadable"; }
            if (Verdicts.Count >= CounterLimits.CachedVerdicts) Verdicts.Clear();
            Verdicts[key] = why ?? "";
            return why;
        }

        /// <summary>The verdict on a folder (its creation time is part of the key, so that a folder that is replaced is judged again): null when it is accepted, else the reason. One query per folder.</summary>
        internal static string Check(string server, string path, long createdMs, Func<string, string> read)
        {
            return Cached(server + "\u0001" + path + "\u0001" + createdMs.ToString(CultureInfo.InvariantCulture), path, read, Judge);
        }

        /// <summary>The verdict on a counter file (its creation time is part of the key, so that a file that is replaced is judged again). One query per file.</summary>
        internal static string CheckFile(string server, string path, long createdMs, Func<string, string> read)
        {
            return Cached("file\u0001" + server + "\u0001" + path + "\u0001" + createdMs.ToString(CultureInfo.InvariantCulture), path, read, Judge);
        }

        /// <summary>The verdict on a name table (its size and times are the stamp, so that a table that changes is judged again). One query per change of a table.</summary>
        internal static string CheckTable(string server, string path, string stamp, Func<string, string> read)
        {
            return Cached("table\u0001" + server + "\u0001" + path + "\u0001" + stamp, path, read, JudgeTable);
        }

        /// <summary>The reason as a sentence about a folder (the identifier is a security identifier, safe text).</summary>
        internal static string Describe(string reason)
        {
            if (reason == "owner") return "is not owned by SYSTEM or Administrators";
            if (reason == "list") return "has no access list";
            if (reason != null && reason.StartsWith("entry:", StringComparison.Ordinal)) return "has an entry that lets another account write in it (" + reason.Substring(6) + ")";
            return "has permissions that cannot be read";
        }

        /// <summary>The reason as a sentence about a name table.</summary>
        internal static string DescribeTable(string reason)
        {
            return reason == "owner" ? "is not owned by SYSTEM, Administrators or TrustedInstaller" : Describe(reason);
        }
    }

    /// <summary>A name table that cannot be used: the reason is text of the engine, never text of the file.</summary>
    internal class TableException : IOException
    {
        public readonly string Reason;
        public TableException(string reason) : base("name table") { Reason = reason; }
    }

    /// <summary>A name table whose permissions are not accepted: it is not used, and the names of the counters stay untranslated. The notice is a sentence of the engine (the file is one of the perfc files, the identifier a security identifier).</summary>
    internal sealed class TableRefused : TableException
    {
        public readonly string Notice;
        public TableRefused(string file, string why) : base("refused") { Notice = "the name table " + file + " " + CounterFolderGuard.DescribeTable(why) + ": it is not used, and the names of the counters stay untranslated"; }
    }

    /// <summary>What a reading of the tables of one server is given and gives back: how to judge a table, whether the time allowance of the tables is used up, and the notices to tell.</summary>
    internal sealed class TableContext
    {
        public Func<string, EntryInfo, string> Judge;
        public Func<bool> Expired = () => false;
        public readonly List<string> Notices = new List<string>();
    }

    /// <summary>
    /// The translation of the names of the header of one server: for a name as the header has it, the English names of the list that it can be, taken from the name tables of the server.
    /// A name that leads to several counters of the list is not translated.
    /// </summary>
    internal sealed class CounterNameMap
    {
        /// <summary>The file of the language that the map comes from.</summary>
        public string File = "";
        readonly Dictionary<string, string[]> _names = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase);

        /// <summary>A name in the form the header has it: printable ASCII, every other character (a pair of surrogates is one) a question mark, no space around it.</summary>
        internal static string Normalize(string text)
        {
            if (text == null) return "";
            var builder = new StringBuilder(text.Length);
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (char.IsHighSurrogate(c) && i + 1 < text.Length && char.IsLowSurrogate(text[i + 1])) { i++; builder.Append('?'); }
                else builder.Append(c >= ' ' && c <= '~' ? c : '?');
            }
            return builder.ToString().Trim();
        }

        internal void Add(string local, string english)
        {
            string key = Normalize(local);
            if (key.Length == 0) return;
            string[] known;
            if (!_names.TryGetValue(key, out known)) { _names[key] = new[] { english }; return; }
            foreach (string name in known) if (string.Equals(name, english, StringComparison.OrdinalIgnoreCase)) return;
            var more = new string[known.Length + 1];
            known.CopyTo(more, 0);
            more[known.Length] = english;
            _names[key] = more;
        }

        internal int Count { get { return _names.Count; } }

        internal IEnumerable<KeyValuePair<string, string[]>> Entries { get { return _names; } }

        /// <summary>
        /// The objects of the list that a column that no counter of the list matches may belong to, when its counter has a name that no table translates and the list does not have: the object is in
        /// the file under names that the language of the server has no table for. None for any other column, and for a column that is not a counter path.
        /// </summary>
        internal static string[] ObjectsOfUnrecognised(string column, CounterNameMap map)
        {
            if (column == null) return new string[0];
            string path = column.Trim();
            if (path.StartsWith("\\\\", StringComparison.Ordinal))
            {
                int slash = path.IndexOf('\\', 2);
                if (slash < 0) return new string[0];
                path = path.Substring(slash);
            }
            int last = path.LastIndexOf('\\');
            if (path.Length < 4 || path[0] != '\\' || last < 2) return new string[0];
            string counterName = path.Substring(last + 1), head = path.Substring(1, last - 1);
            int open = head.IndexOf('(');
            string objectName = open >= 0 ? head.Substring(0, open) : head;
            if (objectName.Length == 0 || counterName.Length == 0) return new string[0];
            if (CounterCatalogue.IsPlannedName(counterName) || (map != null && map._names.ContainsKey(Normalize(counterName)))) return new string[0];
            return map == null ? new[] { objectName } : map.Candidates(objectName);
        }

        /// <summary>The English names that the table gives to a name of the header; null when the table does not know the name.</summary>
        string[] Resolved(string name)
        {
            string[] mapped;
            return _names.TryGetValue(Normalize(name), out mapped) ? mapped : null;
        }

        /// <summary>The English names that a name of the header can be: the ones of the table, and the name itself (a name that the server does not translate).</summary>
        string[] Candidates(string name)
        {
            string[] mapped;
            if (!_names.TryGetValue(Normalize(name), out mapped)) return new[] { name };
            var all = new string[mapped.Length + 1];
            mapped.CopyTo(all, 0);
            all[mapped.Length] = name;
            return all;
        }

        /// <summary>
        /// The column with the English names of the list in place of the names of the server ("\Object(instance)\Counter", the machine and the instance as they are), when exactly one counter of
        /// the list is meant; null when none is, or when several are. The object and the counter must both be named by this table (one that names only one of them is not a translation), and the
        /// pair they give must be a counter of the list. A table that gives a name another counter's meaning is believed: whoever can write the tables of the server controls the server.
        /// </summary>
        internal string Translate(string column)
        {
            if (column == null) return null;
            string path = column.Trim();
            if (path.StartsWith("\\\\", StringComparison.Ordinal))
            {
                int slash = path.IndexOf('\\', 2);
                if (slash < 0) return null;
                path = path.Substring(slash);
            }
            int last = path.LastIndexOf('\\');
            if (path.Length < 4 || path[0] != '\\' || last < 2) return null;
            string counterName = path.Substring(last + 1), head = path.Substring(1, last - 1);
            int open = head.IndexOf('(');
            string objectName = open >= 0 ? head.Substring(0, open) : head, instance = open >= 0 ? head.Substring(open) : "";
            if (objectName.Length == 0 || counterName.Length == 0 || (instance.Length > 0 && instance[instance.Length - 1] != ')')) return null;
            CounterDef found = null;
            string[] objects = Resolved(objectName), counters = Resolved(counterName);
            if (objects == null || counters == null) return null;
            foreach (string o in objects)
                foreach (string c in counters)
                {
                    var def = CounterCatalogue.Planned(o, c);
                    if (def == null) continue;
                    if (found != null && found.Id != def.Id) return null;
                    found = def;
                }
            return found == null ? null : "\\" + found.Object + instance + "\\" + found.Name;
        }
    }

    /// <summary>
    /// The two counter name tables of a server, read as data over the share: System32\perfc009.dat (English) and the file of the language of the server (System32\perfc&lt;id&gt;.dat). A file is
    /// UTF-16 text, every string ended by a NUL, the strings alternating index and name. Nothing in them is executed or kept but the names of the list. The language is not
    /// known from the files alone: the files of the folder are tried (at most TableFilesTried) and the one that translates most columns of the header is the language; what was
    /// read is kept per server, in memory and in the store (what a collection read is there for the next one), and read again only when the size or the last write time of a
    /// file changes and its hash with it.
    /// </summary>
    internal static class CounterNameTables
    {
        internal const string EnglishFile = "perfc009.dat";
        const string StoredTag = "counter-names-1";
        /// <summary>The caps of what is read back from the store: characters, lines, characters of a line.</summary>
        const int StoredChars = 400000, StoredLines = 5000, StoredLine = 1024;

        sealed class Language { public long Size, Write; public string Hash; public CounterNameMap Map; }

        sealed class Entry
        {
            public long Size, Write;
            public string Hash, Chosen;
            /// <summary>What this process read is not in the store yet.</summary>
            public bool Dirty;
            /// <summary>The indexes of the English table whose name is a name of the list, with that name.</summary>
            public Dictionary<int, string> Wanted;
            public readonly Dictionary<string, Language> Languages = new Dictionary<string, Language>(StringComparer.OrdinalIgnoreCase);
        }

        static readonly Dictionary<string, Entry> Servers = new Dictionary<string, Entry>(StringComparer.OrdinalIgnoreCase);

        /// <summary>Tests: the table files opened for reading by this process.</summary>
        internal static int Opened;

        /// <summary>Tests: forgets what is kept.</summary>
        internal static void Forget() { lock (Servers) Servers.Clear(); }

        static Entry EntryOf(string server)
        {
            lock (Servers)
            {
                Entry entry;
                if (!Servers.TryGetValue(server, out entry))
                {
                    if (Servers.Count >= CounterLimits.CachedServers) Servers.Clear();
                    Servers[server] = entry = new Entry();
                }
                return entry;
            }
        }

        static EntryInfo StatFile(string path, CounterLimits limits)
        {
            var info = EntryGuard.Stat(path);
            if (!info.Exists || info.Directory) throw new TableException("not found");
            if (info.Refused) throw new TableException("a link that is not accepted");
            if (info.Length <= 0) throw new TableException("empty");
            if (info.Length > limits.MaxTableBytes) throw new TableException("cap: table bytes");
            return info;
        }

        static byte[] ReadFile(string path, long length, out int got, out string hash, TableContext context)
        {
            Interlocked.Increment(ref Opened);
            byte[] bytes = ArrayPool<byte>.Shared.Rent((int)length);
            try
            {
                got = 0;
                using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1, FileOptions.SequentialScan))
                {
                    while (got < length)
                    {
                        if (context.Expired()) throw new TableException("cap: table seconds");
                        int n = stream.Read(bytes, got, (int)Math.Min(65536L, length - got));
                        if (n <= 0) break;
                        got += n;
                    }
                    if (got == length && stream.ReadByte() >= 0) throw new TableException("cap: table bytes");
                }
                hash = Convert.ToHexString(SHA256.HashData(new ReadOnlySpan<byte>(bytes, 0, got))).Substring(0, 16);
                return bytes;
            }
            catch (Exception)
            {
                ArrayPool<byte>.Shared.Return(bytes);
                throw;
            }
        }

        /// <summary>
        /// The pairs of a table, handed to the visitor: UTF-16 text (a byte order mark is accepted), every string ended by a NUL, the strings alternating index (one to six digits) and name
        /// (no control character), the table ended by one empty string or by its end. The reason when the table is not that or is over a cap; null when it was read.
        /// </summary>
        internal static string ParsePairs(byte[] bytes, int length, CounterLimits limits, Action<int, string> visit)
        {
            if (length < 2 || (length & 1) != 0) return "malformed";
            int at = bytes[0] == 0xFF && bytes[1] == 0xFE ? 2 : 0, pairs = 0;
            var buffer = new char[Math.Max(8, limits.MaxTableNameChars)];
            while (at < length)
            {
                int size = Token(bytes, length, ref at, buffer, 6, -1);
                if (size == 0) return at == length ? null : "malformed";
                if (size < 0) return "malformed";
                int index = 0;
                for (int i = 0; i < size; i++)
                {
                    if (buffer[i] < '0' || buffer[i] > '9') return "malformed";
                    index = index * 10 + (buffer[i] - '0');
                }
                size = Token(bytes, length, ref at, buffer, limits.MaxTableNameChars, -2);
                if (size == -2) return "cap: table name characters";
                if (size <= 0) return "malformed";
                for (int i = 0; i < size; i++) if (buffer[i] < ' ') return "malformed";
                if (++pairs > limits.MaxTablePairs) return "cap: table pairs";
                visit(index, new string(buffer, 0, size));
            }
            return null;
        }

        /// <summary>The next string up to its NUL: its length; -1 when the file ends before the NUL; the code given as overflow when it is longer than max.</summary>
        static int Token(byte[] bytes, int length, ref int at, char[] buffer, int max, int overflow)
        {
            int count = 0;
            while (true)
            {
                if (at + 1 >= length) return -1;
                char c = (char)(bytes[at] | (bytes[at + 1] << 8));
                at += 2;
                if (c == '\0') return count;
                if (count >= max) return overflow;
                buffer[count++] = c;
            }
        }

        /// <summary>Judges a table by its permissions before anything of it is read; a refused table throws TableRefused.</summary>
        static void Vet(TableContext context, string path, EntryInfo info)
        {
            if (context.Judge == null) return;
            string why = context.Judge(path, info);
            if (why != null) throw new TableRefused(System.IO.Path.GetFileName(path), why);
        }

        /// <summary>The visitor of the pairs of a table, which stops at the time allowance (checked every 256 pairs).</summary>
        static Action<int, string> Timed(TableContext context, Action<int, string> visit)
        {
            int seen = 0;
            return (index, name) =>
            {
                if ((++seen & 255) == 0 && context.Expired()) throw new TableException("cap: table seconds");
                visit(index, name);
            };
        }

        static void LoadEnglish(Entry entry, string folder, CounterLimits limits, TableContext context)
        {
            string path = System.IO.Path.Combine(folder, EnglishFile);
            var info = StatFile(path, limits);
            Vet(context, path, info);
            if (entry.Wanted != null && entry.Size == info.Length && entry.Write == info.LastWriteMs) return;
            if (context.Expired()) throw new TableException("cap: table seconds");
            int length; string hash;
            byte[] bytes = ReadFile(path, info.Length, out length, out hash, context);
            try
            {
                if (entry.Wanted == null || entry.Hash != hash)
                {
                    var wanted = new Dictionary<int, string>();
                    string why = ParsePairs(bytes, length, limits, Timed(context, (index, name) => { if (CounterCatalogue.IsPlannedName(name) && !wanted.ContainsKey(index)) wanted[index] = name; }));
                    if (why != null) throw new TableException(why);
                    entry.Wanted = wanted;
                    entry.Languages.Clear();
                    entry.Chosen = null;
                }
            }
            finally { ArrayPool<byte>.Shared.Return(bytes); }
            entry.Size = info.Length; entry.Write = info.LastWriteMs; entry.Hash = hash;
            entry.Dirty = true;
        }

        static Language LoadLanguage(Entry entry, string folder, string file, CounterLimits limits, TableContext context)
        {
            string path = System.IO.Path.Combine(folder, file);
            var info = StatFile(path, limits);
            Vet(context, path, info);
            Language language;
            entry.Languages.TryGetValue(file, out language);
            if (language != null && language.Size == info.Length && language.Write == info.LastWriteMs) return language;
            if (context.Expired()) throw new TableException("cap: table seconds");
            int length; string hash;
            byte[] bytes = ReadFile(path, info.Length, out length, out hash, context);
            try
            {
                if (language == null || language.Hash != hash)
                {
                    var map = new CounterNameMap { File = file };
                    var wanted = entry.Wanted;
                    string why = ParsePairs(bytes, length, limits, Timed(context, (index, name) => { string english; if (wanted.TryGetValue(index, out english)) map.Add(name, english); }));
                    if (why != null) throw new TableException(why);
                    language = new Language { Map = map };
                    entry.Languages[file] = language;
                }
            }
            finally { ArrayPool<byte>.Shared.Return(bytes); }
            language.Size = info.Length; language.Write = info.LastWriteMs; language.Hash = hash;
            entry.Dirty = true;
            return language;
        }

        static bool IsTableName(string name)
        {
            if (name.Length != 12 || !name.StartsWith("perfc", StringComparison.OrdinalIgnoreCase) || !name.EndsWith(".dat", StringComparison.OrdinalIgnoreCase)) return false;
            for (int i = 5; i < 8; i++) if (!Uri.IsHexDigit(name[i])) return false;
            return true;
        }

        static void CheckFolder(string folder)
        {
            var folderEntry = EntryGuard.Stat(folder);
            if (!folderEntry.Exists || !folderEntry.Directory) throw new TableException("not found");
            if (folderEntry.Refused) throw new TableException("a link that is not accepted");
        }

        static List<string> ListLanguages(string folder, CounterLimits limits)
        {
            var names = new List<string>();
            int seen = 0;
            foreach (var file in new DirectoryInfo(folder).EnumerateFiles("perfc*.dat"))
            {
                if (++seen > limits.MaxTableFilesListed) break;
                if (IsTableName(file.Name) && !string.Equals(file.Name, EnglishFile, StringComparison.OrdinalIgnoreCase)) names.Add(file.Name);
            }
            names.Sort(StringComparer.OrdinalIgnoreCase);
            return names;
        }

        static int Score(CounterNameMap map, IList<string> columns, IList<int> unmatched)
        {
            int score = 0;
            foreach (int i in unmatched)
            {
                string english = map.Translate(columns[i]);
                CounterDef def; string instance;
                if (english != null && CounterCatalogue.TryColumn(english, out def, out instance)) score++;
            }
            return score;
        }

        /// <summary>One language file that translates at least one column of the header, and how many.</summary>
        sealed class Candidate { public CounterNameMap Map; public int Score; }

        /// <summary>The counter that each unmatched column is for in a map, as text: the columns that the map does not translate to a planned counter are empty.</summary>
        static string Reading(CounterNameMap map, IList<string> columns, IList<int> unmatched)
        {
            var text = new StringBuilder();
            foreach (int i in unmatched)
            {
                string english = map.Translate(columns[i]);
                CounterDef def; string instance;
                if (english != null && CounterCatalogue.TryColumn(english, out def, out instance)) text.Append(def.Id.ToString(CultureInfo.InvariantCulture)).Append(':').Append(instance);
                text.Append('\n');
            }
            return text.ToString();
        }

        /// <summary>
        /// The map that translates the columns of a header that are not in English (the indexes in unmatched), or null when no table of the folder translates one, when a table that would is refused
        /// for its permissions, or when two tables translate the header differently and nothing says which language the file is written in. Of the files of the languages, the one that translates the
        /// most columns to planned counters is the language; two that translate the same most and read every column alike are the same language, and the first in the order of the names is taken;
        /// two that read a column differently cannot be told apart (the first field of the header gives the zone, not the language), and none is used: the columns stay unmatched and the notice says so.
        /// Throws a TableException or an IOException when the tables cannot be read (the caller does not read the file then).
        /// </summary>
        internal static CounterNameMap For(string server, string folder, IList<string> columns, IList<int> unmatched, CounterLimits limits, TableContext context = null)
        {
            if (context == null) context = new TableContext();
            var entry = EntryOf(server);
            lock (entry)
            {
                CheckFolder(folder);
                try
                {
                    if (entry.Wanted == null && entry.Chosen != null)
                    {
                        // what the store gave: valid while the two files are the ones it was made from
                        Language stored;
                        string englishPath = System.IO.Path.Combine(folder, EnglishFile), chosenPath = System.IO.Path.Combine(folder, entry.Chosen);
                        var englishInfo = StatFile(englishPath, limits);
                        Vet(context, englishPath, englishInfo);
                        var chosenInfo = StatFile(chosenPath, limits);
                        Vet(context, chosenPath, chosenInfo);
                        if (entry.Size == englishInfo.Length && entry.Write == englishInfo.LastWriteMs && entry.Languages.TryGetValue(entry.Chosen, out stored) && stored.Size == chosenInfo.Length &&
                            stored.Write == chosenInfo.LastWriteMs && Score(stored.Map, columns, unmatched) > 0) return stored.Map;
                        entry.Chosen = null; entry.Languages.Clear(); entry.Hash = null;
                    }
                    LoadEnglish(entry, folder, limits, context);
                }
                catch (TableRefused refused) { context.Notices.Add(refused.Notice); return null; }
                if (entry.Chosen != null)
                {
                    Language chosen = null;
                    try { chosen = LoadLanguage(entry, folder, entry.Chosen, limits, context); }
                    catch (TableRefused refused) { context.Notices.Add(refused.Notice); entry.Languages.Remove(entry.Chosen); entry.Chosen = null; }
                    if (chosen != null)
                    {
                        if (Score(chosen.Map, columns, unmatched) > 0) return chosen.Map;
                        entry.Chosen = null;
                    }
                }
                var files = ListLanguages(folder, limits);
                var found = new List<Candidate>();
                int attempted = 0, failed = 0, refusedCount = 0;
                string reason = "unreadable";
                foreach (string file in files)
                {
                    if (attempted >= limits.MaxTableFilesTried) break;
                    attempted++;
                    Language language;
                    try { language = LoadLanguage(entry, folder, file, limits, context); }
                    catch (TableRefused refused) { refusedCount++; context.Notices.Add(refused.Notice); continue; }
                    catch (TableException error) { failed++; reason = error.Reason; continue; }
                    catch (IOException) { failed++; continue; }
                    int score = Score(language.Map, columns, unmatched);
                    if (score > 0) found.Add(new Candidate { Map = language.Map, Score = score });
                }
                if (found.Count == 0)
                {
                    if (failed > 0 && failed + refusedCount == attempted) throw new TableException(reason);
                    entry.Chosen = null;
                    entry.Dirty = true;
                    return null;
                }
                int top = found.Max(c => c.Score);
                var best = found.Where(c => c.Score == top).ToList();
                string first = Reading(best[0].Map, columns, unmatched);
                for (int i = 1; i < best.Count; i++)
                {
                    if (string.Equals(Reading(best[i].Map, columns, unmatched), first, StringComparison.Ordinal)) continue;
                    context.Notices.Add("the name tables " + string.Join(", ", best.Select(c => c.Map.File)) + " translate the header differently and nothing in the file says which language it is written in: its names are not translated");
                    entry.Chosen = null;
                    entry.Dirty = true;
                    return null;
                }
                entry.Chosen = best[0].Map.File;
                entry.Dirty = true;
                return best[0].Map;
            }
        }

        /// <summary>What a process read for a server, as text for the store (the stamps of the two files, and the names of the language that translate to the list); null when there is nothing new.</summary>
        internal static string Export(string server)
        {
            Entry entry;
            lock (Servers) { if (!Servers.TryGetValue(server, out entry)) return null; }
            lock (entry)
            {
                Language chosen;
                if (!entry.Dirty || entry.Chosen == null || entry.Hash == null || !entry.Languages.TryGetValue(entry.Chosen, out chosen)) return null;
                var text = new StringBuilder();
                text.Append(StoredTag).Append('\n');
                text.Append("E ").Append(entry.Size.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(entry.Write.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(entry.Hash).Append('\n');
                text.Append("L ").Append(entry.Chosen).Append(' ').Append(chosen.Size.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(chosen.Write.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(chosen.Hash).Append('\n');
                foreach (var pair in chosen.Map.Entries)
                {
                    text.Append("N ").Append(pair.Key);
                    foreach (string name in pair.Value) text.Append('\t').Append(name);
                    text.Append('\n');
                }
                entry.Dirty = false;
                return text.ToString();
            }
        }

        static bool Number(string text, out long value)
        {
            return long.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out value);
        }

        static bool IsHash(string text)
        {
            if (text == null || text.Length != 16) return false;
            foreach (char c in text) if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F'))) return false;
            return true;
        }

        /// <summary>
        /// Takes what the store holds for a server (written by Export), when this process has nothing for it: the text must be exactly that form, within its caps, and every English name in it a name of the
        /// list; anything else is ignored and the tables are read.
        /// </summary>
        internal static void Seed(string server, string text)
        {
            if (string.IsNullOrEmpty(text) || text.Length > StoredChars) return;
            string[] lines = text.Split('\n');
            if (lines.Length < 4 || lines.Length > StoredLines || lines[0] != StoredTag) return;
            string[] english = lines[1].Split(' '), language = lines[2].Split(' ');
            long englishSize, englishWrite, size, write;
            if (english.Length != 4 || english[0] != "E" || !Number(english[1], out englishSize) || !Number(english[2], out englishWrite) || !IsHash(english[3])) return;
            if (language.Length != 5 || language[0] != "L" || !IsTableName(language[1]) || !Number(language[2], out size) || !Number(language[3], out write) || !IsHash(language[4])) return;
            var map = new CounterNameMap { File = language[1] };
            for (int i = 3; i < lines.Length; i++)
            {
                string line = lines[i];
                if (line.Length == 0 && i == lines.Length - 1) break;
                if (line.Length < 3 || line.Length > StoredLine || !line.StartsWith("N ", StringComparison.Ordinal)) return;
                string[] parts = line.Substring(2).Split('\t');
                if (parts.Length < 2 || parts[0].Length == 0 || !string.Equals(CounterNameMap.Normalize(parts[0]), parts[0], StringComparison.Ordinal)) return;
                for (int k = 1; k < parts.Length; k++)
                {
                    if (!CounterCatalogue.IsPlannedName(parts[k])) return;
                    map.Add(parts[0], parts[k]);
                }
            }
            if (map.Count == 0) return;
            lock (Servers)
            {
                if (Servers.ContainsKey(server)) return;
                if (Servers.Count >= CounterLimits.CachedServers) Servers.Clear();
                var entry = new Entry { Size = englishSize, Write = englishWrite, Hash = english[3], Chosen = language[1] };
                entry.Languages[language[1]] = new Language { Size = size, Write = write, Hash = language[4], Map = map };
                Servers[server] = entry;
            }
        }
    }

    /// <summary>The translation of the headers of one server for one collection: the folder of the tables of the server, and what went wrong the last time.</summary>
    internal sealed class CounterTranslator
    {
        readonly string _server, _folder;
        readonly CounterLimits _limits;
        /// <summary>The reason of the last failure (text of the engine).</summary>
        public string Problem = "";

        readonly TableContext _context = new TableContext();
        readonly Func<double> _runSeconds;
        readonly Stopwatch _used = new Stopwatch();

        /// <summary>The server's tables are judged by judge (null: not judged); the time allowance of the tables is inside what is left of the one of the collection, which runSeconds says it has used.</summary>
        public CounterTranslator(string server, string folder, CounterLimits limits, Func<string, EntryInfo, string> judge = null, Func<double> runSeconds = null)
        {
            _server = server; _folder = folder; _limits = limits; _runSeconds = runSeconds;
            _context.Judge = judge;
            _context.Expired = () => Allowance() <= 0;
        }

        /// <summary>The seconds that reading the tables may still take: what is left of the allowance of the tables, and of the allowance of the collection when it is shorter. Never negative.</summary>
        internal static double TableAllowance(double tableSeconds, double usedSeconds, double runSeconds, double runUsedSeconds)
        {
            return Math.Max(0, Math.Min(tableSeconds - usedSeconds, runSeconds - runUsedSeconds));
        }

        double Allowance() { return TableAllowance(_limits.MaxTableSeconds, _used.Elapsed.TotalSeconds, _limits.MaxRunSeconds, _runSeconds == null ? 0 : _runSeconds()); }

        /// <summary>The sentences about the tables that were not told yet (a table refused, two languages that cannot be told apart); they are given once.</summary>
        public string[] TakeNotices()
        {
            lock (_context.Notices) { var notices = _context.Notices.ToArray(); _context.Notices.Clear(); return notices; }
        }

        /// <summary>false when the tables cannot be read; true with a null map when no table translates a column.</summary>
        public bool TryGet(IList<string> columns, IList<int> unmatched, out CounterNameMap map)
        {
            map = null;
            _used.Start();
            try
            {
                if (_context.Expired()) throw new TableException("cap: table seconds");
                map = CounterNameTables.For(_server, _folder, columns, unmatched, _limits, _context);
                return true;
            }
            catch (TableException error) { Problem = error.Reason; return false; }
            catch (IOException) { Problem = "unreadable"; return false; }
            catch (UnauthorizedAccessException) { Problem = "access denied"; return false; }
            finally { _used.Stop(); }
        }
    }

    /// <summary>One series of a file: a counter and the instance kept.</summary>
    internal sealed class CounterSeries
    {
        public CounterDef Def;
        public string Instance;
    }

    /// <summary>The series of one counter that are folded into the row of the server (the rule is the Rollup of the counter in the catalogue).</summary>
    internal sealed class CounterGroup
    {
        public CounterDef Def;
        public int[] Members;
    }

    /// <summary>The columns of a header, matched to the list.</summary>
    internal sealed class CounterLayout
    {
        public int Columns;
        public long OffsetMs;
        public string Hash = "";
        public readonly List<CounterSeries> Series = new List<CounterSeries>();
        /// <summary>The counters whose instances are folded into one row for the server, in the order of the numbers.</summary>
        public readonly List<CounterGroup> Groups = new List<CounterGroup>();
        /// <summary>For each field of a line, the series it feeds (-1: none).</summary>
        public int[] SeriesOfField;
        /// <summary>The columns of the header that the tables of the server translated to a counter of the list.</summary>
        public int Translated;
        /// <summary>Mailbox counters that are in the header (a Mailbox run without any started before Exchange).</summary>
        public int ExchangeColumns;
        public bool TooManyColumns, TooManyInstances, TooManySeries, Cut;
        /// <summary>The header ends with the description of the set, so that every row has one more field than the counters.</summary>
        public bool HasDescription;
        /// <summary>The planned counters of the role, and the ones among them that have no column; the objects that lack (English names of the list).</summary>
        public int Planned, Missing;
        public readonly List<string> MissingObjects = new List<string>();
        /// <summary>The planned counters whose object is in the header but whose names no table translates, and their objects (Missing counts only the counters of an object that has no column).</summary>
        public int Unrecognised;
        public readonly List<string> UnrecognisedObjects = new List<string>();
        /// <summary>The columns of the header that are planned counters of the role.</summary>
        public int Matched;
        /// <summary>The table of names that translated the header (empty: none).</summary>
        public string Table = "";
        /// <summary>The header had columns that no counter of the list matches in English, and the tables of the server were asked to translate them.</summary>
        public bool Tried;
        /// <summary>The name tables of the header as the log says them.</summary>
        public string Names = "";
        public string Problem, ProblemText = "";

        /// <summary>One line for the status: how many planned counters have no column or are not recognised in the language of the server, and which objects they belong to; empty when none lacks.</summary>
        public string Gap()
        {
            if (Missing == 0 && Unrecognised == 0) return "";
            string planned = Planned.ToString(CultureInfo.InvariantCulture), text = "";
            if (Missing > 0) text = Missing.ToString(CultureInfo.InvariantCulture) + " of " + planned + " planned counters have no column (" + string.Join(", ", MissingObjects) + ")";
            if (Unrecognised > 0) text += (text.Length > 0 ? "; " : "") + Unrecognised.ToString(CultureInfo.InvariantCulture) + " of " + planned + " planned counters are not recognised in this server's language (" + string.Join(", ", UnrecognisedObjects) + ")";
            return text;
        }
    }

    internal struct CounterStat { public int Counter; public string Instance; public long N; public double Sum, Min, Max; }

    internal sealed class CounterMinute { public int Counter; public string Instance; public float[] Values; public double Ratio; }

    /// <summary>The state of a file after an hour is applied.</summary>
    internal sealed class CounterPosition { public long Offset, Lines, Kept, Noise, LastMs, Shift; }

    /// <summary>One hour of one server, ready to write.</summary>
    internal sealed class CounterHour
    {
        public long HourMs;
        public readonly List<CounterStat> Stats = new List<CounterStat>(), Details = new List<CounterStat>();
        public readonly List<CounterMinute> Minutes = new List<CounterMinute>();
        /// <summary>The queue lengths of the hour, as the queue history stores them (the queue log and the performance log fill the same accumulator); null when the hour has none.</summary>
        public TransportAcc Queue;
        public CounterPosition After;
    }

    /// <summary>What the reader got from one file.</summary>
    internal sealed class CounterRead
    {
        public string Server, Path, Name;
        public long Length, LastWriteMs, CreatedMs, FolderCreatedMs;
        public readonly List<CounterHour> Hours = new List<CounterHour>();
        public CounterFileInfo Info = new CounterFileInfo();
        public CounterPosition Position = new CounterPosition();
        public long Rows, Values, Refused, Dropped, NewestMs, FirstMs, BytesRead;
        public bool ExchangeMissing, Complete, Skipped;
        /// <summary>The planned counters without a column in the header (null when the header was not read) and the table that translated it.</summary>
        public string Gap, Table, Names;
        public int Matched, HeaderColumns;
        public readonly List<string> Warnings = new List<string>();
        public string Failure;
    }

    /// <summary>The reader of one counter file.</summary>
    internal static class CounterReader
    {
        static string Decode(ReadOnlySpan<byte> text)
        {
            var chars = new char[Math.Min(text.Length, 1024)];
            for (int i = 0; i < chars.Length; i++) chars[i] = text[i] >= (byte)' ' && text[i] <= (byte)'~' ? (char)text[i] : '?';
            return new string(chars);
        }

        /// <summary>The next field of a line: its content without the quotes (a doubled quote stays as it is, nothing in the file uses one); false after the last field.</summary>
        static bool NextField(ReadOnlySpan<byte> line, scoped ref int at, out ReadOnlySpan<byte> field)
        {
            field = default;
            if (at > line.Length) return false;
            int start = at;
            if (start < line.Length && line[start] == (byte)'"')
            {
                int end = start + 1;
                while (end < line.Length && !(line[end] == (byte)'"' && (end + 1 >= line.Length || line[end + 1] == CounterCsvLanguage.FieldSeparator))) end++;
                field = line.Slice(start + 1, Math.Min(end, line.Length) - start - 1);
                at = end + 2;
                if (at > line.Length) at = line.Length + 1;
                return true;
            }
            int comma = line.Slice(start).IndexOf(CounterCsvLanguage.FieldSeparator);
            if (comma < 0) { field = line.Slice(start); at = line.Length + 1; return true; }
            field = line.Slice(start, comma);
            at = start + comma + 1;
            return true;
        }

        /// <summary>
        /// The counters that every set has, on every role: a header that has one of them in English is an English header and is never translated (no table is read).
        /// </summary>
        const int AnchorProcessor = 14, AnchorMemory = 16;

        /// <summary>
        /// The header: the offset of the zone and the columns that are in the list. A problem is a file that is not a counter file. Every field after the first is a counter path (it
        /// starts with a backslash) up to the description of the set, which is the last field and may hold commas and quotes that are not doubled: everything from the first field that is not
        /// a path is the description. A column that is not in English is translated through the name tables of the server (translator), when there is one.
        /// </summary>
        internal static CounterLayout ParseHeader(ReadOnlySpan<byte> line, string role, bool databases, CounterLimits limits, CounterTranslator translator = null)
        {
            var layout = new CounterLayout();
            int at = 0;
            ReadOnlySpan<byte> field;
            if (!NextField(line, ref at, out field) || field.Length < CounterCsvLanguage.HeaderMarker.Length) { layout.Problem = "format"; return layout; }
            for (int i = 0; i < CounterCsvLanguage.HeaderMarker.Length; i++)
                if (char.ToUpperInvariant((char)field[i]) != CounterCsvLanguage.HeaderMarker[i]) { layout.Problem = "format"; return layout; }
            int minutes;
            if (!CounterCsvLanguage.TryParseOffsetMinutes(field, out minutes)) { layout.Problem = "offset"; return layout; }
            layout.OffsetMs = minutes * 60000L;
            layout.Hash = Convert.ToHexString(SHA256.HashData(line.ToArray())).Substring(0, 16);
            var texts = new List<string>();
            while (NextField(line, ref at, out field))
            {
                if (field.Length == 0 || field[0] != (byte)'\\') { layout.HasDescription = true; break; }
                if (texts.Count >= limits.MaxColumns) { layout.TooManyColumns = true; break; }
                texts.Add(Decode(field));
            }
            int count0 = texts.Count;
            var defs = new CounterDef[count0];
            var instances = new string[count0];
            bool english = false, tried = false;
            CounterNameMap map = null;
            for (int i = 0; i < count0; i++)
            {
                if (!CounterCatalogue.TryColumn(texts[i], out defs[i], out instances[i])) continue;
                if (defs[i].Id == AnchorProcessor || defs[i].Id == AnchorMemory) english = true;
            }
            if (!english && translator != null && count0 > 0)
            {
                var unmatched = new List<int>();
                for (int i = 0; i < count0; i++) if (defs[i] == null) unmatched.Add(i);
                if (unmatched.Count > 0 && !translator.TryGet(texts, unmatched, out map)) { layout.Problem = "names"; layout.ProblemText = translator.Problem; return layout; }
                tried = unmatched.Count > 0;
                if (unmatched.Count > 0 && map != null)
                {
                    layout.Table = map.File;
                    foreach (int i in unmatched)
                    {
                        string translated = map.Translate(texts[i]);
                        if (translated != null && CounterCatalogue.TryColumn(translated, out defs[i], out instances[i])) layout.Translated++;
                    }
                }
            }
            var fields = new List<int>(count0);
            var perCounter = new Dictionary<int, int>();
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var byKey = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var allowed = new HashSet<int>(CounterCatalogue.ForRole(role).Select(c => c.Id));
            var present = new HashSet<int>();
            for (int index = 1; index <= count0; index++)
            {
                fields.Add(-1);
                CounterDef def = defs[index - 1];
                string instance = instances[index - 1];
                if (def == null) continue;
                if (!allowed.Contains(def.Id)) continue;
                layout.Matched++;
                present.Add(def.Id);
                if (def.MailboxOnly) layout.ExchangeColumns++;
                if (def.PerDatabase && !databases) continue;
                string key = def.Id.ToString(CultureInfo.InvariantCulture) + "\u0001" + instance;
                int known;
                if (byKey.TryGetValue(key, out known))
                {
                    if (def.MergeSameName) fields[index - 1] = known;
                    continue;
                }
                int count;
                perCounter.TryGetValue(def.Id, out count);
                if (count >= limits.MaxInstancesPerCounter) { layout.TooManyInstances = true; layout.Cut = true; continue; }
                if (instance.Length > 0 && !names.Contains(instance) && names.Count >= limits.MaxInstancesPerServer) { layout.TooManyInstances = true; layout.Cut = true; continue; }
                if (layout.Series.Count >= limits.MaxSeriesPerFile) { layout.TooManySeries = true; layout.Cut = true; continue; }
                perCounter[def.Id] = count + 1;
                if (instance.Length > 0) names.Add(instance);
                layout.Series.Add(new CounterSeries { Def = def, Instance = instance });
                byKey[key] = layout.Series.Count - 1;
                fields[index - 1] = layout.Series.Count - 1;
            }
            layout.Columns = count0;
            layout.SeriesOfField = new int[layout.Columns];
            for (int i = 0; i < layout.Columns; i++) layout.SeriesOfField[i] = fields[i];
            foreach (var counter in CounterCatalogue.All)
            {
                if (counter.Rollup == InstanceRollup.Single) continue;
                var members = new List<int>();
                int own = -1;
                for (int s = 0; s < layout.Series.Count; s++)
                {
                    if (layout.Series[s].Def != counter) continue;
                    members.Add(s);
                    if (layout.Series[s].Instance.Length == 0) own = s;
                }
                if (members.Count == 0) continue;
                layout.Groups.Add(new CounterGroup { Def = counter, Members = own >= 0 ? new[] { own } : members.ToArray() });
            }
            var inHeader = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < count0; i++)
            {
                if (defs[i] != null) continue;
                foreach (string name in CounterNameMap.ObjectsOfUnrecognised(texts[i], map)) inHeader.Add(name);
            }
            foreach (var counter in CounterCatalogue.ForRole(role))
            {
                if (counter.PerDatabase && !databases) continue;
                layout.Planned++;
                if (present.Contains(counter.Id)) continue;
                if (inHeader.Contains(counter.Object))
                {
                    layout.Unrecognised++;
                    if (!layout.UnrecognisedObjects.Contains(counter.Object)) layout.UnrecognisedObjects.Add(counter.Object);
                    continue;
                }
                layout.Missing++;
                if (!layout.MissingObjects.Contains(counter.Object)) layout.MissingObjects.Add(counter.Object);
            }
            layout.Tried = tried;
            layout.Names = english ? "no name table read (English header)" : layout.Table.Length > 0 ? "name tables " + CounterNameTables.EnglishFile + " and " + layout.Table : tried ? "no name table translated a column" : "no name table read";
            return layout;
        }

        /// <summary>The accumulators of the hour that is open: one slot per series, nothing per sample.</summary>
        sealed class Open
        {
            public long HourMs = long.MinValue;
            public readonly long[] N;
            public readonly double[] Sum, Min, Max;
            public readonly int[] MinuteSlot;
            public readonly float[] Minutes;
            public readonly int[] Active;
            public int ActiveCount;
            public long Lines, Kept, Noise;
            /// <summary>The accumulators of the counters whose instances are folded into one row: one slot per group, nothing per sample.</summary>
            public readonly long[] GroupN;
            public readonly double[] GroupSum, GroupMin, GroupMax;

            public Open(CounterLayout layout)
            {
                int n = layout.Series.Count, groups = layout.Groups.Count;
                N = new long[n]; Sum = new double[n]; Min = new double[n]; Max = new double[n]; Active = new int[n];
                GroupN = new long[groups]; GroupSum = new double[groups]; GroupMin = new double[groups]; GroupMax = new double[groups];
                MinuteSlot = new int[n];
                int slots = 0;
                for (int i = 0; i < n; i++) MinuteSlot[i] = layout.Series[i].Def.HasThreshold || layout.Series[i].Def.HasMinutesAbove ? slots++ : -1;
                Minutes = new float[slots * 60];
                Reset(long.MinValue);
            }

            /// <summary>Adds one value to the row of a group.</summary>
            public void Add(int group, double value)
            {
                if (GroupN[group] == 0) { GroupSum[group] = value; GroupMin[group] = value; GroupMax[group] = value; }
                else { GroupSum[group] += value; if (value < GroupMin[group]) GroupMin[group] = value; if (value > GroupMax[group]) GroupMax[group] = value; }
                GroupN[group]++;
            }

            /// <summary>Empties the hour and starts the next one (the counts of the rows go with it).</summary>
            public void Reset(long hour)
            {
                HourMs = hour;
                Array.Clear(N, 0, N.Length);
                Array.Clear(GroupN, 0, GroupN.Length);
                Array.Fill(Minutes, float.NaN);
                ActiveCount = 0;
                Lines = 0; Kept = 0; Noise = 0;
            }
        }

        /// <summary>The rank of the minutes of a counter kept for any value above its floor: before the ones of an hour that is only near a threshold.</summary>
        const double MinutesAboveRatio = 1000;

        static CounterHour Build(Open open, CounterLayout layout, CounterPosition after, TransportAcc queue)
        {
            var hour = new CounterHour { HourMs = open.HourMs, After = after, Queue = queue != null && queue.Five.Count > 0 ? queue : null };
            var perCounter = new Dictionary<int, List<int>>();
            for (int k = 0; k < open.ActiveCount; k++)
            {
                int s = open.Active[k];
                var def = layout.Series[s].Def;
                if (def.PerDatabase && def.KeepsDetail)
                {
                    List<int> list;
                    if (!perCounter.TryGetValue(def.Id, out list)) perCounter[def.Id] = list = new List<int>();
                    list.Add(s);
                }
                if (def.KeepsInstances) hour.Details.Add(new CounterStat { Counter = def.Id, Instance = layout.Series[s].Instance, N = open.N[s], Sum = open.Sum[s], Min = open.Min[s], Max = open.Max[s] });
                if (def.Rollup != InstanceRollup.Single) continue;
                hour.Stats.Add(new CounterStat { Counter = def.Id, Instance = layout.Series[s].Instance, N = open.N[s], Sum = open.Sum[s], Min = open.Min[s], Max = open.Max[s] });
            }
            for (int g = 0; g < layout.Groups.Count; g++)
                if (open.GroupN[g] > 0) hour.Stats.Add(new CounterStat { Counter = layout.Groups[g].Def.Id, Instance = "", N = open.GroupN[g], Sum = open.GroupSum[g], Min = open.GroupMin[g], Max = open.GroupMax[g] });
            var candidates = new List<KeyValuePair<double, int>>();
            for (int k = 0; k < open.ActiveCount; k++)
            {
                int s = open.Active[k];
                var def = layout.Series[s].Def;
                if (!def.PerDatabase && def.HasThreshold)
                {
                    double figure = def.Figure(open.N[s], open.Sum[s], open.Min[s], open.Max[s]);
                    if (def.Approaches(figure)) candidates.Add(new KeyValuePair<double, int>(def.Ratio(figure), s));
                }
                else if (!def.PerDatabase && def.HasMinutesAbove && open.Max[s] > def.MinutesAbove) candidates.Add(new KeyValuePair<double, int>(MinutesAboveRatio, s));
            }
            foreach (var pair in perCounter.OrderBy(p => p.Key))
            {
                var def = CounterCatalogue.ById(pair.Key);
                var ranked = pair.Value.OrderByDescending(s => open.Max[s]).ThenBy(s => layout.Series[s].Instance, StringComparer.OrdinalIgnoreCase).ToList();
                int taken = 0;
                foreach (int s in ranked)
                {
                    double figure = def.Figure(open.N[s], open.Sum[s], open.Min[s], open.Max[s]);
                    bool over = def.IsOver(figure);
                    if (!over && taken >= CounterCatalogue.WorstInstances) continue;
                    taken++;
                    hour.Details.Add(new CounterStat { Counter = def.Id, Instance = layout.Series[s].Instance, N = open.N[s], Sum = open.Sum[s], Min = open.Min[s], Max = open.Max[s] });
                    if (def.Approaches(figure)) candidates.Add(new KeyValuePair<double, int>(def.Ratio(figure), s));
                }
            }
            foreach (var pair in candidates.OrderByDescending(c => c.Key).ThenBy(c => layout.Series[c.Value].Def.Id).ThenBy(c => layout.Series[c.Value].Instance, StringComparer.OrdinalIgnoreCase))
            {
                var series = layout.Series[pair.Value];
                var values = new float[60];
                Array.Copy(open.Minutes, open.MinuteSlot[pair.Value] * 60, values, 0, 60);
                hour.Minutes.Add(new CounterMinute { Counter = series.Def.Id, Instance = series.Instance, Values = values, Ratio = pair.Key });
            }
            hour.Stats.Sort((a, b) => a.Counter != b.Counter ? a.Counter.CompareTo(b.Counter) : string.Compare(a.Instance, b.Instance, StringComparison.OrdinalIgnoreCase));
            return hour;
        }


        /// <summary>The lines of a file one at a time, in bytes: the complete lines only (a last line without a line break is left), none longer than the cap (a longer one is reported and skipped).</summary>
        sealed class LineSource
        {
            readonly Stream _stream;
            readonly byte[] _buffer;
            readonly long _limit;
            int _position, _length;
            long _bufferStart;
            readonly byte[] _line;
            int _maxLine;

            public LineSource(Stream stream, byte[] buffer, byte[] line, long limit) { _stream = stream; _buffer = buffer; _line = line; _limit = limit; }

            /// <summary>Starts reading at an offset of the file.</summary>
            public void Reset(long offset, int maxLine)
            {
                _stream.Seek(offset, SeekOrigin.Begin);
                _bufferStart = offset; _position = 0; _length = 0; _maxLine = maxLine;
            }

            public ReadOnlySpan<byte> Line(int length) { return new ReadOnlySpan<byte>(_line, 0, length); }

            long Position { get { return _bufferStart + _position; } }

            /// <summary>The next complete line: its length without the line break (and without a carriage return), whether it was too long (then it is not kept), where it starts and where the next one does. false at the end of what can be read.</summary>
            public bool Next(out int length, out bool oversized, out long start, out long next)
            {
                length = 0; oversized = false; start = Position; next = start;
                int kept = 0;
                while (true)
                {
                    if (_position == _length)
                    {
                        long after = _bufferStart + _length;
                        int room = (int)Math.Min(_buffer.Length, _limit - after);
                        if (room <= 0) return false;
                        int got = _stream.Read(_buffer, 0, room);
                        if (got <= 0) return false;
                        _bufferStart = after; _position = 0; _length = got;
                    }
                    int lf = Array.IndexOf(_buffer, (byte)'\n', _position, _length - _position);
                    int take = (lf >= 0 ? lf : _length) - _position;
                    if (!oversized)
                    {
                        if (kept + take > _maxLine) oversized = true;
                        else { Buffer.BlockCopy(_buffer, _position, _line, kept, take); kept += take; }
                    }
                    _position += take;
                    if (lf >= 0)
                    {
                        _position++;
                        next = Position;
                        if (!oversized && kept > 0 && _line[kept - 1] == (byte)'\r') kept--;
                        length = oversized ? 0 : kept;
                        return true;
                    }
                }
            }
        }

        /// <summary>
        /// Reads the new part of one file. The hours that are complete are returned with the position of the file after each; the hour in progress is returned too when the
        /// file is closed. Never throws for a content problem: the read says what it found. An exception of the file system is the caller's.
        /// </summary>
        internal static CounterRead Read(string path, string server, string role, bool databases, CounterLimits limits, CounterTranslator translator, long nowMs, long createdMs, long lastWriteMs, long length,
            FileState state, CounterFileInfo known, long highWaterMs, bool closed, bool expired = false, long queueCutoffMs = 0)
        {
            var read = new CounterRead { Server = server, Path = path, Length = length, LastWriteMs = lastWriteMs, CreatedMs = createdMs };
            long cap = Math.Min(length, limits.MaxFileBytes);
            byte[] chunk = ArrayPool<byte>.Shared.Rent(65536);
            byte[] line = ArrayPool<byte>.Shared.Rent(Math.Max(limits.MaxHeaderBytes, limits.MaxLineBytes) + 2);
            try
            {
                using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1, FileOptions.SequentialScan))
                {
                    var source = new LineSource(stream, chunk, line, cap);
                    int len; bool over; long start, next;
                    source.Reset(0, limits.MaxHeaderBytes);
                    if (!source.Next(out len, out over, out start, out next)) { read.Skipped = true; return read; }
                    if (over)
                    {
                        read.Info.Final = true; read.Info.Cap = "header"; read.Info.Created = createdMs;
                        read.Warnings.Add("the header is longer than " + limits.MaxHeaderBytes.ToString(CultureInfo.InvariantCulture) + " bytes: the file is not read (cap: header bytes)");
                        return read;
                    }
                    var layout = ParseHeader(source.Line(len), role, databases, limits, translator);
                    if (layout.Problem == "names")
                    {
                        read.Skipped = true;
                        read.Warnings.Add("the names of the counters cannot be translated now (the name tables of the server: " + layout.ProblemText + "): the file is read again at the next collection");
                        return read;
                    }
                    if (layout.Problem != null)
                    {
                        read.Info.Final = true; read.Info.Cap = "format"; read.Info.Created = createdMs;
                        read.Warnings.Add("the file is not a performance counter file: it is not read");
                        return read;
                    }
                    read.Gap = layout.Gap(); read.Table = layout.Table; read.Names = layout.Names; read.Matched = layout.Matched; read.HeaderColumns = layout.Columns;
                    long headerEnd = next;
                    bool same = known.Created == createdMs && known.Header == layout.Hash && state.Offset >= headerEnd && state.Offset <= cap;
                    long lastMs = same ? state.LastMs : 0, shift = same ? known.Shift : 0;
                    long committedLines = same ? state.Lines : 0, committedKept = same ? state.Kept : 0, committedNoise = same ? state.Noise : 0;
                    long resume = same ? state.Offset : headerEnd;
                    read.FirstMs = same ? state.FirstMs : 0;
                    read.Info.Created = createdMs; read.Info.Header = layout.Hash; read.Info.Shift = shift;
                    if (layout.TooManyColumns) { read.Warnings.Add("more than " + limits.MaxColumns.ToString(CultureInfo.InvariantCulture) + " columns: the others are ignored (cap: columns)"); read.Info.Cap = "columns"; }
                    if (layout.TooManyInstances) { read.Warnings.Add("more instances than " + limits.MaxInstancesPerCounter.ToString(CultureInfo.InvariantCulture) + " for a counter or " + limits.MaxInstancesPerServer.ToString(CultureInfo.InvariantCulture) + " for the server: the others are ignored (cap: instances)"); read.Info.Cap = "instances"; }
                    if (layout.TooManySeries) { read.Warnings.Add("more series than " + limits.MaxSeriesPerFile.ToString(CultureInfo.InvariantCulture) + " in a file: the others are ignored (cap: series)"); read.Info.Cap = "series"; }
                    read.ExchangeMissing = string.Equals(role, "Mailbox", StringComparison.OrdinalIgnoreCase) && layout.ExchangeColumns == 0;
                    read.Position = new CounterPosition { Offset = same ? state.Offset : 0, Lines = committedLines, Kept = committedKept, Noise = committedNoise, LastMs = lastMs, Shift = shift };
                    if (layout.Tried && layout.Translated == 0)
                    {
                        // The tables of the server gave no name to the columns that are not in English (they may be unusable for a moment): nothing of the file is applied yet, so that the hours are not
                        // read without their translated columns, and the file is tried again at the next collection, until its folder is older than the runs the set keeps or the tries are used up.
                        int tries = known.Header == layout.Hash ? known.Tries : 0;
                        if (!expired && !(closed && tries + 1 >= limits.MaxHeaderTries))
                        {
                            read.Info.Tries = closed ? tries + 1 : tries;
                            read.Complete = false; read.Info.Final = false;
                            read.Gap = null; read.Table = null; read.Names = null;
                            read.Warnings.Add("no column of the header could be translated by the name tables: the file is read again at the next collection");
                            return read;
                        }
                        if (read.Info.Cap.Length == 0) read.Info.Cap = "names";
                        read.Warnings.Add("no column of the header could be translated by the name tables: only its columns in English are read (cap: header tries)");
                    }
                    if (layout.Series.Count == 0) { read.Complete = closed; read.Info.Final = closed; return read; }

                    var open = new Open(layout);
                    var rowValue = new double[layout.Series.Count];
                    var rowHas = new bool[layout.Series.Count];
                    var queueMetric = new int[layout.Series.Count];
                    for (int s = 0; s < queueMetric.Length; s++) queueMetric[s] = QueueMetrics.MetricOfCounter(layout.Series[s].Def.Id);
                    var queue = new TransportAcc();
                    long previousUtc = lastMs, lastApplied = lastMs, appliedShift = shift, rowsThisRead = 0, consumed = resume, baseLines = committedLines;
                    bool anyPrevious = lastMs > 0, capped = false;
                    long utcLimit = nowMs + limits.FutureMs;
                    source.Reset(resume, limits.MaxLineBytes);
                    var seen = new HashSet<string>(StringComparer.Ordinal);
                    while (source.Next(out len, out over, out start, out next))
                    {
                        if (baseLines + rowsThisRead >= limits.MaxRowsPerFile)
                        {
                            read.Warnings.Add("more than " + limits.MaxRowsPerFile.ToString(CultureInfo.InvariantCulture) + " rows in a file: the rest is skipped (cap: rows)");
                            read.Info.Cap = "rows"; capped = true;
                            break;
                        }
                        read.BytesRead += next - start;
                        if (len == 0 && !over) { consumed = next; continue; }
                        rowsThisRead++;
                        if (over)
                        {
                            if (seen.Add("line")) read.Warnings.Add("a line is longer than " + limits.MaxLineBytes.ToString(CultureInfo.InvariantCulture) + " bytes: it is skipped (cap: line bytes)");
                            if (read.Info.Cap.Length == 0) read.Info.Cap = "line";
                            open.Lines++; open.Noise++; read.Refused++; consumed = next;
                            continue;
                        }
                        var row = source.Line(len);
                        int at = 0;
                        ReadOnlySpan<byte> field;
                        long local;
                        if (!NextField(row, ref at, out field) || !CounterCsvLanguage.TryParseTime(field, out local)) { open.Lines++; open.Noise++; read.Refused++; consumed = next; continue; }
                        long utc = local + layout.OffsetMs + shift, newShift = shift;
                        if (anyPrevious)
                        {
                            long delta = utc - previousUtc;
                            if (!(delta > 0 && delta <= CounterLimits.MaxStepMs))
                            {
                                bool stepped = false;
                                for (int trial = 0; trial < 2 && !stepped; trial++)
                                {
                                    long hour = trial == 0 ? 3600000L : -3600000L, moved = delta + hour;
                                    if (moved > 0 && moved <= CounterLimits.MaxStepMs) { utc += hour; newShift += hour; stepped = true; }
                                }
                                if (!stepped && delta <= 0) { open.Lines++; open.Noise++; read.Refused++; consumed = next; continue; }
                            }
                        }
                        if (utc > utcLimit || utc > lastWriteMs + limits.FutureMs || utc < createdMs - limits.FutureMs) { open.Lines++; open.Noise++; read.Refused++; consumed = next; continue; }
                        // the values
                        Array.Clear(rowHas, 0, rowHas.Length);
                        int column = 0, droppedInRow = 0, noiseInRow = 0, keptInRow = 0;
                        bool malformed = false;
                        int extra = 0;
                        while (NextField(row, ref at, out field))
                        {
                            if (column >= layout.Columns)
                            {
                                if (layout.TooManyColumns) break;
                                if (layout.HasDescription && extra == 0) { extra++; continue; }
                                malformed = true; break;
                            }
                            int s = layout.SeriesOfField[column++];
                            if (s < 0 || CounterCsvLanguage.IsNoValue(field)) continue;
                            double value;
                            if (!CounterCsvLanguage.TryParseNumber(field, out value)) { noiseInRow++; continue; }
                            var def = layout.Series[s].Def;
                            if (value < def.Min || value > def.Max) { droppedInRow++; continue; }
                            if (rowHas[s]) { if (value > rowValue[s]) rowValue[s] = value; }
                            else { rowValue[s] = value; rowHas[s] = true; }
                        }
                        if (!layout.TooManyColumns && (column != layout.Columns || extra != (layout.HasDescription ? 1 : 0))) malformed = true;
                        if (malformed) { open.Lines++; open.Noise++; read.Refused++; consumed = next; continue; }
                        // the row is good
                        previousUtc = utc; anyPrevious = true; shift = newShift;
                        if (utc > read.NewestMs) read.NewestMs = utc;
                        consumed = next;
                        if (utc <= highWaterMs) { open.Lines++; continue; }
                        long rowHour = Store.FloorHour(utc);
                        if (open.HourMs == long.MinValue) open.HourMs = rowHour;
                        else if (rowHour != open.HourMs)
                        {
                            committedLines += open.Lines; committedKept += open.Kept; committedNoise += open.Noise;
                            var after = new CounterPosition { Offset = start, Lines = committedLines, Kept = committedKept, Noise = committedNoise, LastMs = lastApplied, Shift = appliedShift };
                            read.Hours.Add(Build(open, layout, after, queue));
                            queue = new TransportAcc();
                            open.Reset(rowHour);
                        }
                        appliedShift = newShift;
                        if (read.FirstMs == 0) read.FirstMs = utc;
                        open.Lines++;
                        open.Noise += droppedInRow + noiseInRow; read.Dropped += droppedInRow;
                        int minute = (int)((utc - open.HourMs) / 60000L);
                        if (minute < 0) minute = 0; else if (minute > 59) minute = 59;
                        for (int s = 0; s < rowHas.Length; s++)
                        {
                            if (!rowHas[s]) continue;
                            double value = rowValue[s];
                            if (open.N[s] == 0) { open.Active[open.ActiveCount++] = s; open.Sum[s] = value; open.Min[s] = value; open.Max[s] = value; }
                            else { open.Sum[s] += value; if (value < open.Min[s]) open.Min[s] = value; if (value > open.Max[s]) open.Max[s] = value; }
                            open.N[s]++;
                            keptInRow++;
                            int slot = open.MinuteSlot[s];
                            if (slot >= 0)
                            {
                                int index = slot * 60 + minute;
                                float stored = open.Minutes[index];
                                if (float.IsNaN(stored) || value > stored) open.Minutes[index] = (float)value;
                            }
                            if (queueMetric[s] != 0 && (queueCutoffMs <= 0 || utc >= queueCutoffMs)) queue.Add(utc, queueMetric[s], value);
                        }
                        for (int g = 0; g < layout.Groups.Count; g++)
                        {
                            var group = layout.Groups[g];
                            var rule = group.Def.Rollup;
                            int present = 0;
                            double total = 0, worst = double.MinValue;
                            foreach (int s in group.Members)
                            {
                                if (!rowHas[s]) continue;
                                double value = rowValue[s];
                                if (rule == InstanceRollup.Pooled) { open.Add(g, value); continue; }
                                present++; total += value;
                                if (value > worst) worst = value;
                            }
                            if (present > 0) open.Add(g, rule == InstanceRollup.Total ? total : worst);
                        }
                        open.Kept += keptInRow;
                        lastApplied = utc;
                    }
                    // the end of what can be read: an hour in progress is applied when the file is closed or its cap was reached
                    bool finished = closed || capped;
                    if (length > limits.MaxFileBytes && !capped)
                    {
                        capped = true; finished = true;
                        read.Info.Cap = "bytes";
                        read.Warnings.Add("the file is longer than " + limits.MaxFileBytes.ToString(CultureInfo.InvariantCulture) + " bytes: the rest is skipped (cap: file bytes)");
                    }
                    if (finished && open.HourMs != long.MinValue)
                    {
                        committedLines += open.Lines; committedKept += open.Kept; committedNoise += open.Noise;
                        var after = new CounterPosition { Offset = consumed, Lines = committedLines, Kept = committedKept, Noise = committedNoise, LastMs = lastApplied, Shift = appliedShift };
                        read.Hours.Add(Build(open, layout, after, queue));
                        open.Reset(long.MinValue);
                    }
                    read.Info.Final = finished;
                    read.Complete = finished;
                    if (read.Hours.Count > 0) read.Position = read.Hours[read.Hours.Count - 1].After;
                    read.Info.Shift = read.Position.Shift;
                    read.Rows = committedLines - (same ? state.Lines : 0);
                    read.Values = committedKept - (same ? state.Kept : 0);
                }
            }
            finally
            {
                ArrayPool<byte>.Shared.Return(chunk);
                ArrayPool<byte>.Shared.Return(line);
            }
            return read;
        }
    }

    /// <summary>The collection of the counter files of the servers.</summary>
    public static class CounterCollector
    {
        /// <summary>Tests: called with the name of a step ("hour" after each hour is committed, "file" after the last state of a file is committed). A hook that throws simulates a kill.</summary>
        internal static Action<string> StepHook;
        /// <summary>Folders listed and files opened by this process (tests: nothing is listed or read while the source is off).</summary>
        internal static int Listings, FilesOpened;

        /// <summary>A hook of the tests threw: the collection stops as a killed process does, nothing after the step is written.</summary>
        sealed class StepKilled : Exception { public StepKilled(Exception inner) : base("step hook", inner) { } }

        static void Step(string step)
        {
            var hook = StepHook;
            if (hook == null) return;
            try { hook(step); }
            catch (Exception error) { throw new StepKilled(error); }
        }

        sealed class Item
        {
            public CounterRequest Request;
            public CounterServerResult Result;
            public CounterRead Read;
            public FileState State;
            public bool End;
        }

        sealed class Context
        {
            public Store Store;
            public CollectionClock Clock;
            public long NowMs;
            public CounterRun Run;
            public BlockingCollection<Item> Queue;
            public Dictionary<string, long> Names;
            public readonly Dictionary<string, int> NewNames = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            public readonly HashSet<string> Failed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            public readonly object Lock = new object();
            public readonly HashSet<string> Warned = new HashSet<string>(StringComparer.Ordinal);
            public volatile bool Abort;
        }

        sealed class CollectionClock
        {
            readonly Stopwatch _watch = Stopwatch.StartNew();
            public double Seconds { get { return _watch.Elapsed.TotalSeconds; } }
        }

        static void Note(Context c, string level, string server, string text, string once = null)
        {
            lock (c.Lock)
            {
                if (once != null && !c.Warned.Add(server + "\u0001" + once)) return;
                c.Run.Messages.Add(level + "|Counters " + server + ": " + text);
                if (level == "WARN") c.Run.Warnings++;
            }
        }

        /// <summary>
        /// Reads the counter files of the servers and stores their hours. One reader thread per server (at most four at the same time) lists the folder and reads the
        /// files; this thread writes: one transaction per hour, with the state of the file. A server that fails is a warning and does not stop the others.
        /// </summary>
        public static CounterRun Collect(Store store, CounterRequest[] requests, long nowMs)
        {
            var run = new CounterRun();
            if (requests == null || requests.Length == 0) return run;
            var clock = new CollectionClock();
            run.Asked = requests.Length;
            var context = new Context { Store = store, Clock = clock, NowMs = nowMs, Run = run, Queue = new BlockingCollection<Item>(16) };
            context.Names = store.PerfInstanceNames();
            var states = new Dictionary<string, Dictionary<string, FileState>>(StringComparer.OrdinalIgnoreCase);
            var marks = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            foreach (var request in requests)
            {
                if (request == null || string.IsNullOrWhiteSpace(request.Server)) continue;
                states[request.Server] = store.CounterFileStates(request.Server);
                marks[request.Server] = store.CounterHighWater(request.Server);
                CounterNameTables.Seed(request.Server, store.CounterNames(request.Server));
            }
            var readers = Task.Run(() =>
            {
                try
                {
                    Parallel.ForEach(requests.Where(r => r != null && !string.IsNullOrWhiteSpace(r.Server)), new ParallelOptions { MaxDegreeOfParallelism = Math.Max(1, Math.Min(4, requests.Length)) }, request =>
                    {
                        var result = new CounterServerResult { Server = request.Server };
                        lock (context.Lock) run.Servers.Add(result);
                        try { ReadServer(context, request, result, states[request.Server], marks[request.Server]); }
                        catch (Exception error)
                        {
                            result.Failed = true;
                            Note(context, "WARN", request.Server, "the counter files could not be read (" + error.GetType().Name + ").");
                        }
                        context.Queue.Add(new Item { Request = request, Result = result, End = true });
                    });
                }
                finally { context.Queue.CompleteAdding(); }
            });
            try
            {
                foreach (var item in context.Queue.GetConsumingEnumerable())
                {
                    if (item.End || item.Read == null) continue;
                    if (context.Failed.Contains(item.Request.Server)) continue;
                    try { Apply(context, item); }
                    catch (Exception error) when (!(error is StepKilled))
                    {
                        item.Result.Failed = true;
                        context.Failed.Add(item.Request.Server);
                        Note(context, "WARN", item.Request.Server, "the counters could not be stored (" + error.GetType().Name + "); the next collection reads the file again.");
                    }
                }
            }
            finally
            {
                context.Abort = true;
                try { foreach (var left in context.Queue.GetConsumingEnumerable()) { } } catch (Exception) { }
                readers.Wait();
            }
            run.TimeUp = run.Servers.Any(s => s.TimeUp);
            run.Seconds = clock.Seconds;
            foreach (var request in requests)
            {
                if (request == null || string.IsNullOrWhiteSpace(request.Server)) continue;
                string names = CounterNameTables.Export(request.Server);
                if (names == null) continue;
                try { using (var tx = store.Begin()) { store.SaveCounterNames(tx, request.Server, names); tx.Commit(); } }
                catch (Exception) { }
            }
            foreach (var result in run.Servers.OrderBy(s => s.Server, StringComparer.OrdinalIgnoreCase))
            {
                if (result.Gap == null || result.Failed) continue;
                if (string.Equals(store.CounterGap(result.Server) ?? "", result.Gap, StringComparison.Ordinal)) continue;
                try { using (var tx = store.Begin()) { store.SaveCounterGap(tx, result.Server, result.Gap); tx.Commit(); } }
                catch (Exception) { continue; }
                run.Messages.Add("INFO|Counters " + result.Server + ": " + (result.Gap.Length == 0 ? "every planned counter has a column." : result.Gap + "."));
            }
            foreach (var result in run.Servers.OrderBy(s => s.Server, StringComparer.OrdinalIgnoreCase))
            {
                if (result.Failed || (result.Names == null && !result.Refused)) continue;
                var parts = new List<string>();
                if (result.Names != null) parts.Add("header read with " + result.Names + "; " + result.Matched.ToString(CultureInfo.InvariantCulture) + " of " + result.Columns.ToString(CultureInfo.InvariantCulture) + " columns matched planned counters");
                if (result.Permissions.Length > 0) parts.Add(result.Permissions);
                if (parts.Count == 0) continue;
                string basis = string.Join("; ", parts);
                if (string.Equals(store.CounterBasis(result.Server) ?? "", basis, StringComparison.Ordinal)) continue;
                try { using (var tx = store.Begin()) { store.SaveCounterBasis(tx, result.Server, basis); tx.Commit(); } }
                catch (Exception) { continue; }
                run.Messages.Add("INFO|Counters " + result.Server + ": " + basis + ".");
            }
            foreach (var result in run.Servers.OrderBy(s => s.Server, StringComparer.OrdinalIgnoreCase))
            {
                if (!result.FolderFound) continue;
                long stored = 0;
                try { stored = store.CounterHighWater(result.Server); } catch (Exception) { }
                string age = stored > 0 ? "newest stored sample " + Math.Max(0, (nowMs - stored) / 60000L).ToString(CultureInfo.InvariantCulture) + " min old" : "no measurement yet";
                run.Messages.Add("INFO|Counters " + result.Server + ": " + result.FilesRead.ToString(CultureInfo.InvariantCulture) + " file(s) read, " + result.Hours.ToString(CultureInfo.InvariantCulture) + " hour(s) stored, " +
                    result.Values.ToString(CultureInfo.InvariantCulture) + " value(s), " + age + ".");
            }
            return run;
        }

        // ------------------------------------------------------------------ the reader threads

        sealed class Folder { public string Name, Path; public long CreatedMs; public bool Newer, Beyond; }

        /// <summary>How the descriptor of a folder or of a file is read: over the share from the folder or the file; in the tests only when the test gives its descriptors (null: not judged).</summary>
        static Func<string, string> DescriptorReader(CounterRequest request, bool file)
        {
            var given = request.SecurityForTests;
            if (request.RootForTests == null) return file ? (Func<string, string>)CounterFolderGuard.ReadFileDescriptor : CounterFolderGuard.ReadDescriptor;
            if (given == null) return null;
            return p =>
            {
                string descriptor;
                if (given.TryGetValue(p, out descriptor) || given.TryGetValue("", out descriptor)) return descriptor;
                throw new IOException("no descriptor");
            };
        }

        /// <summary>Why the permissions of a folder are not accepted (null when they are).</summary>
        static string FolderVerdict(CounterRequest request, string path, long createdMs)
        {
            var read = DescriptorReader(request, false);
            return read == null ? null : CounterFolderGuard.Check(request.Server, path, createdMs, read);
        }

        /// <summary>Why the permissions of a counter file are not accepted (null when they are): the rule of the folders, asked once for the file.</summary>
        static string FileVerdict(CounterRequest request, string path, long createdMs)
        {
            var read = DescriptorReader(request, true);
            return read == null ? null : CounterFolderGuard.CheckFile(request.Server, path, createdMs, read);
        }

        /// <summary>The judge of the name tables of a server (null when they are not judged): the rule of the folders, with TrustedInstaller as a possible owner, asked once for each change of a table.</summary>
        static Func<string, EntryInfo, string> TableJudge(CounterRequest request)
        {
            var read = DescriptorReader(request, true);
            if (read == null) return null;
            string server = request.Server;
            return (path, info) => CounterFolderGuard.CheckTable(server, path, info.Length.ToString(CultureInfo.InvariantCulture) + ":" + info.CreatedMs.ToString(CultureInfo.InvariantCulture) + ":" + info.LastWriteMs.ToString(CultureInfo.InvariantCulture), read);
        }

        /// <summary>The sentences about the tables that the translator has to tell, once for each sentence and server.</summary>
        static void TellTables(Context c, string server, CounterTranslator translator)
        {
            if (translator == null) return;
            foreach (string notice in translator.TakeNotices()) Note(c, "WARN", server, notice + ".", "table:" + notice);
        }

        static void ReadServer(Context c, CounterRequest request, CounterServerResult result, Dictionary<string, FileState> states, long highWater)
        {
            string server = request.Server;
            var limits = request.Limits ?? new CounterLimits();
            string root = request.RootForTests ?? CounterSetNames.ShareRoot(server);
            if (root == null) { result.Refused = true; Note(c, "WARN", server, "the name of the server is not a plausible server name: its counters are not read."); return; }
            Interlocked.Increment(ref Listings);
            if (request.RootForTests == null)
            {
                string share = "\\\\" + server + "\\" + CounterSetNames.ShareName;
                string parent = share;
                foreach (string part in CounterSetNames.RootRelative.Split('\\'))
                {
                    parent += "\\" + part;
                    var step = EntryGuard.Stat(parent);
                    if (step.Exists && step.Refused) { result.Refused = true; Note(c, "WARN", server, "a folder on the way to the counter folder is a link that is not accepted: its counters are not read."); return; }
                    if (!step.Exists) break;
                }
            }
            var entry = EntryGuard.Stat(root);
            if (!entry.Exists || !entry.Directory) { Note(c, "WARN", server, "no counter folder (" + root + "): nothing to read. The source is on and the collector set is not created or not running on this server, or it was created less than an hour ago and has not started yet (Windows creates the folder at its first start, at the next full hour). -Mode Status -CounterSetCommands prints what to paste on the server to create or check the set."); return; }
            if (entry.Refused) { result.Refused = true; Note(c, "WARN", server, "the counter folder is a link that is not accepted: its counters are not read."); return; }
            string rootVerdict = FolderVerdict(request, root, entry.CreatedMs);
            bool judged = request.RootForTests == null || request.SecurityForTests != null;
            if (rootVerdict != null)
            {
                result.Refused = true;
                result.Permissions = "permissions refused: the counter folder " + CounterFolderGuard.Describe(rootVerdict);
                Note(c, "WARN", server, "the counter folder " + CounterFolderGuard.Describe(rootVerdict) + ": nothing is read for this server.");
                return;
            }
            result.FolderFound = true;
            var folders = new List<Folder>();
            int listed = 0;
            foreach (var directory in new DirectoryInfo(root).EnumerateDirectories())
            {
                if (++listed > limits.MaxFoldersListed) { Note(c, "WARN", server, "more than " + limits.MaxFoldersListed.ToString(CultureInfo.InvariantCulture) + " folders in the counter folder: the others are not listed (cap: folders listed).", "folders"); break; }
                if (!CounterSetNames.IsRunFolderName(directory.Name)) continue;
                if ((directory.Attributes & FileAttributes.ReparsePoint) != 0 && EntryGuard.Stat(directory.FullName).Refused) { Note(c, "WARN", server, "a run folder is a link that is not accepted: it is not read.", "folder-link"); continue; }
                folders.Add(new Folder { Name = directory.Name, Path = directory.FullName, CreatedMs = new DateTimeOffset(directory.CreationTimeUtc).ToUnixTimeMilliseconds() });
            }
            if (folders.Count == 0) Note(c, "INFO", server, "the counter folder holds no run yet: the collector set starts its first run at the next full hour of the server.");
            folders.Sort((a, b) => a.CreatedMs != b.CreatedMs ? a.CreatedMs.CompareTo(b.CreatedMs) : string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase));
            for (int i = 0; i < folders.Count - 1; i++) folders[i].Newer = true;
            for (int i = 0; i < folders.Count; i++) folders[i].Beyond = folders.Count - 1 - i >= limits.MaxRetainedRuns;
            var candidates = new List<Folder>();
            foreach (var folder in folders)
            {
                string file = System.IO.Path.Combine(folder.Path, CounterSetNames.FileName);
                FileState known;
                if (states.TryGetValue(Store.FileKey(server, file), out known) && CounterFileInfo.Parse(known.Fields).Final && CounterFileInfo.Parse(known.Fields).FolderCreated == folder.CreatedMs) continue;
                candidates.Add(folder);
            }
            if (candidates.Count > limits.MaxFilesPerServer)
            {
                Note(c, "WARN", server, "more than " + limits.MaxFilesPerServer.ToString(CultureInfo.InvariantCulture) + " run folders to read: only the newest ones are read (cap: files per collection).", "files");
                candidates.RemoveRange(0, candidates.Count - limits.MaxFilesPerServer);
            }
            foreach (var folder in candidates)
            {
                string verdict = FolderVerdict(request, folder.Path, folder.CreatedMs);
                if (verdict != null)
                {
                    result.Refused = true;
                    result.Permissions = "permissions refused: the run folder " + folder.Name + " " + CounterFolderGuard.Describe(verdict);
                    Note(c, "WARN", server, "the run folder " + folder.Name + " " + CounterFolderGuard.Describe(verdict) + ": nothing is read for this server.");
                    return;
                }
            }
            if (judged) result.Permissions = "permissions of the counter folder, of its run folders and of their counter files accepted";
            string tables = request.RootForTests == null ? CounterSetNames.TablesFolder(server) : request.TablesForTests;
            var translator = tables == null ? null : new CounterTranslator(server, tables, limits, judged ? TableJudge(request) : null, () => c.Clock.Seconds);
            long serverBytes = 0;
            foreach (var folder in candidates)
            {
                if (c.Abort) return;
                if (c.Clock.Seconds >= limits.MaxRunSeconds)
                {
                    result.TimeUp = true;
                    Note(c, "INFO", server, "the time allowance of the counters is used up: the other files wait for the next collection.", "time");
                    return;
                }
                if (serverBytes >= limits.MaxServerBytes)
                {
                    Note(c, "WARN", server, "more than " + limits.MaxServerBytes.ToString(CultureInfo.InvariantCulture) + " bytes read in one collection: the other files wait for the next one (cap: bytes per collection).", "bytes");
                    return;
                }
                string path = System.IO.Path.Combine(folder.Path, CounterSetNames.FileName);
                var info = EntryGuard.Stat(path);
                if (!info.Exists || info.Directory || info.Length <= 0) continue;
                if (info.Refused) { Note(c, "WARN", server, "the counter file of " + folder.Name + " is a link that is not accepted: it is not read.", "file-link"); continue; }
                FileState state;
                string key = Store.FileKey(server, path);
                if (!states.TryGetValue(key, out state)) state = new FileState { Server = server, Kind = CounterSetNames.Kind, Path = path };
                var known = CounterFileInfo.Parse(state.Fields);
                if (known.Final && known.Created == info.CreatedMs) { continue; }
                bool fileJudged = known.Judged && known.Created == info.CreatedMs;
                if (judged && !fileJudged)
                {
                    string fileVerdict = FileVerdict(request, path, info.CreatedMs);
                    if (fileVerdict != null)
                    {
                        result.Refused = true;
                        result.Permissions = "permissions refused: the counter file of " + folder.Name + " " + CounterFolderGuard.Describe(fileVerdict);
                        Note(c, "WARN", server, "the counter file of " + folder.Name + " " + CounterFolderGuard.Describe(fileVerdict) + ": it is not read.", "file-permissions:" + folder.Name);
                        continue;
                    }
                    fileJudged = true;
                }
                bool closed = folder.Newer || (state.Id > 0 && state.Size == info.Length && state.LastWriteMs == info.LastWriteMs && c.NowMs - info.LastWriteMs >= limits.StableAfterMs);
                Interlocked.Increment(ref FilesOpened);
                CounterRead read;
                try
                {
                    try { read = CounterReader.Read(path, server, request.Role, request.Databases, limits, translator, c.NowMs, info.CreatedMs, info.LastWriteMs, info.Length, state, known, highWater, closed, folder.Beyond, request.QueueCutoffMs); }
                    finally { TellTables(c, server, translator); }
                }
                catch (IOException) { Note(c, "WARN", server, "the counter file of " + folder.Name + " cannot be opened now: it is read again at the next collection.", "open"); continue; }
                catch (UnauthorizedAccessException) { Note(c, "WARN", server, "the counter file of " + folder.Name + " cannot be read (access denied): it is read again at the next collection.", "denied"); continue; }
                read.Name = folder.Name; read.FolderCreatedMs = folder.CreatedMs; read.Info.FolderCreated = folder.CreatedMs; read.Info.Created = info.CreatedMs; read.Info.Judged = fileJudged;
                serverBytes += read.BytesRead;
                foreach (string warning in read.Warnings) Note(c, "WARN", server, folder.Name + ": " + warning + ".", "w:" + warning);
                if (read.Skipped) continue;
                if (read.Gap != null && !read.ExchangeMissing) { result.Gap = read.Gap; result.Table = read.Table; result.Names = read.Names; result.Matched = read.Matched; result.Columns = read.HeaderColumns; }
                if (read.ExchangeMissing) { result.ExchangeMissing = true; Note(c, "WARN", server, folder.Name + ": the run has no Exchange counter (it started before Exchange); the machine counters are kept.", "exchange:" + folder.Name); }
                if (read.Hours.Count > 0 && read.Hours[read.Hours.Count - 1].After.LastMs > highWater) highWater = read.Hours[read.Hours.Count - 1].After.LastMs;
                c.Queue.Add(new Item { Request = request, Result = result, Read = read, State = state });
            }
        }

        // ------------------------------------------------------------------ the writer

        static void Apply(Context c, Item item)
        {
            var read = item.Read; var state = item.State; var result = item.Result;
            string server = item.Request.Server;
            result.FilesRead++;
            if (read.NewestMs > result.NewestMs) result.NewestMs = read.NewestMs;
            var limits = item.Request.Limits ?? new CounterLimits();
            foreach (var hour in read.Hours)
            {
                var tx = c.Store.Begin();
                var added = new List<string>();
                try
                {
                    var written = WriteHour(c, tx, server, hour, added, limits, item.Request.QueueDetailCutoffMs);
                    var after = hour.After;
                    SaveState(c, tx, state, read, after, false);
                    tx.Commit();
                    result.Hours++;
                    result.Rows += after.Lines - state.Lines;
                    result.Values += written;
                }
                catch (Exception)
                {
                    try { tx.Rollback(); } catch (Exception) { }
                    foreach (string name in added) { c.Names.Remove(name); }
                    ForgetNew(c, server, added.Count);
                    throw;
                }
                finally { tx.Dispose(); }
                // the stored state is now the one of this hour
                state.Offset = hour.After.Offset; state.Lines = hour.After.Lines; state.Kept = hour.After.Kept; state.Noise = hour.After.Noise; state.LastMs = hour.After.LastMs;
                Step("hour");
            }
            using (var tx = c.Store.Begin())
            {
                SaveState(c, tx, state, read, read.Position, read.Info.Final);
                if (read.NewestMs > 0) c.Store.SaveCounterNewest(tx, server, read.NewestMs);
                tx.Commit();
            }
            Step("file");
        }

        static void ForgetNew(Context c, string server, int count)
        {
            int n;
            if (c.NewNames.TryGetValue(server, out n)) c.NewNames[server] = Math.Max(0, n - count);
        }

        static void SaveState(Context c, SqliteTransaction tx, FileState state, CounterRead read, CounterPosition position, bool final)
        {
            var info = new CounterFileInfo { Created = read.Info.Created, FolderCreated = read.Info.FolderCreated, Header = read.Info.Header, Shift = position.Shift, Final = final, Cap = read.Info.Cap, Judged = read.Info.Judged, Tries = read.Info.Tries };
            state.Offset = position.Offset; state.Size = read.Length; state.LastWriteMs = read.LastWriteMs;
            state.Fields = info.Text();
            state.Lines = position.Lines; state.Kept = position.Kept; state.Noise = position.Noise; state.LastMs = position.LastMs;
            if (read.FirstMs > 0 && (state.FirstMs == 0 || read.FirstMs < state.FirstMs)) state.FirstMs = read.FirstMs;
            c.Store.SaveFile(state, tx);
        }

        const string UpsertStat = "INSERT INTO {0}({1},server,counter,instance,n,sum,min,max) VALUES(@h,@s,@c,@i,@n,@sum,@min,@max) ON CONFLICT({1},server,counter,instance) DO UPDATE SET n=n+excluded.n,sum=sum+excluded.sum,min=MIN(min,excluded.min),max=MAX(max,excluded.max);";

        /// <summary>The id of an instance name (0: the server itself; -1: the name is not stored, a cap is reached).</summary>
        static long InstanceId(Context c, SqliteTransaction tx, string server, string name, List<string> added, CounterLimits limits)
        {
            if (name.Length == 0) return Store.PerfServerInstance;
            long id;
            if (c.Names.TryGetValue(name, out id)) return id;
            int newOnes;
            c.NewNames.TryGetValue(server, out newOnes);
            if (c.Names.Count >= limits.MaxInstanceNames) { Note(c, "WARN", server, "the dictionary of the instances is full (" + limits.MaxInstanceNames.ToString(CultureInfo.InvariantCulture) + " names): new names are not stored (cap: instance names).", "names"); return -1; }
            if (newOnes >= limits.MaxNewInstanceNamesPerServer) { Note(c, "WARN", server, "more than " + limits.MaxNewInstanceNamesPerServer.ToString(CultureInfo.InvariantCulture) + " new instance names in one collection: the others are not stored (cap: new instance names).", "newnames"); return -1; }
            id = c.Store.AddPerfInstance(tx, name);
            c.Names[name] = id;
            c.NewNames[server] = newOnes + 1;
            added.Add(name);
            return id;
        }

        static long WriteHour(Context c, SqliteTransaction tx, string server, CounterHour hour, List<string> added, CounterLimits limits, long queueDetailCutoffMs)
        {
            long values = 0;
            if (hour.Queue != null) c.Store.WriteTransportRows(tx, server, hour.Queue, QueueMetrics.SourceCounters, queueDetailCutoffMs);
            foreach (var target in new[] { new KeyValuePair<string, List<CounterStat>>("perf_stat_hour", hour.Stats), new KeyValuePair<string, List<CounterStat>>("perf_detail_hour", hour.Details) })
            {
                if (target.Value.Count == 0) continue;
                using (var command = c.Store.Command(string.Format(CultureInfo.InvariantCulture, UpsertStat, target.Key, "hour_ms"), tx))
                {
                    var h = command.Parameters.Add("@h", SqliteType.Integer); var s = command.Parameters.Add("@s", SqliteType.Text); var counter = command.Parameters.Add("@c", SqliteType.Integer);
                    var instance = command.Parameters.Add("@i", SqliteType.Integer); var n = command.Parameters.Add("@n", SqliteType.Integer); var sum = command.Parameters.Add("@sum", SqliteType.Real);
                    var min = command.Parameters.Add("@min", SqliteType.Real); var max = command.Parameters.Add("@max", SqliteType.Real);
                    h.Value = hour.HourMs; s.Value = server;
                    foreach (var stat in target.Value)
                    {
                        long id = InstanceId(c, tx, server, stat.Instance, added, limits);
                        if (id < 0) continue;
                        counter.Value = (long)stat.Counter; instance.Value = id; n.Value = stat.N; sum.Value = stat.Sum; min.Value = stat.Min; max.Value = stat.Max;
                        command.ExecuteNonQuery();
                        if (target.Key == "perf_stat_hour") values += stat.N;
                    }
                }
            }
            if (hour.Minutes.Count > 0)
            {
                long dayStart = hour.HourMs - ((hour.HourMs % 86400000L + 86400000L) % 86400000L);
                long today = c.Store.CountPerfMinutes(tx, server, dayStart, dayStart + 86400000L);
                int stored = 0;
                foreach (var minute in hour.Minutes)
                {
                    if (stored >= limits.MaxMinuteRowsPerHour || today + stored >= limits.MaxMinuteRowsPerDay)
                    {
                        Note(c, "WARN", server, "the minutes of an hour near a threshold are kept for at most " + limits.MaxMinuteRowsPerHour.ToString(CultureInfo.InvariantCulture) + " series an hour and " + limits.MaxMinuteRowsPerDay.ToString(CultureInfo.InvariantCulture) + " a day: the others are not kept (cap: minute rows).", "minutes");
                        break;
                    }
                    long id = InstanceId(c, tx, server, minute.Instance, added, limits);
                    if (id < 0) continue;
                    c.Store.WritePerfMinute(tx, hour.HourMs, server, minute.Counter, id, minute.Values);
                    stored++;
                }
            }
            return values;
        }
    }

    public sealed partial class Store
    {
        /// <summary>The states of the counter files of a server, by file key.</summary>
        internal Dictionary<string, FileState> CounterFileStates(string server)
        {
            var map = new Dictionary<string, FileState>(StringComparer.OrdinalIgnoreCase);
            using (var c = Command("SELECT s.id,s.path,s.file_key,s.offset,s.size,s.last_write_ms,COALESCE(d.text,s.fields),s.first_ms,s.last_ms,s.lines,s.kept,s.noise FROM source_file s LEFT JOIN source_fields d ON d.id=s.fields_id WHERE s.server=@s AND s.kind=@k AND s.file_key IS NOT NULL;"))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@k", CounterSetNames.Kind);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                        map[r.GetString(2)] = new FileState
                        {
                            Id = r.GetInt64(0), Server = server, Kind = CounterSetNames.Kind, Path = r.GetString(1), Offset = r.GetInt64(3), Size = r.GetInt64(4),
                            LastWriteMs = r.IsDBNull(5) ? 0 : r.GetInt64(5), Fields = r.IsDBNull(6) ? null : r.GetString(6), FirstMs = r.IsDBNull(7) ? 0 : r.GetInt64(7),
                            LastMs = r.IsDBNull(8) ? 0 : r.GetInt64(8), Lines = r.GetInt64(9), Kept = r.GetInt64(10), Noise = r.GetInt64(11)
                        };
            }
            return map;
        }

        /// <summary>The newest sample applied for a server (0: none): no sample at or before it is applied again.</summary>
        internal long CounterHighWater(string server)
        {
            using (var c = Command("SELECT MAX(last_ms) FROM source_file WHERE server=@s AND kind=@k;"))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@k", CounterSetNames.Kind);
                object value = c.ExecuteScalar();
                return value == null || value is DBNull ? 0 : Convert.ToInt64(value, CultureInfo.InvariantCulture);
            }
        }

        /// <summary>The dictionary of the instances, name to number.</summary>
        internal Dictionary<string, long> PerfInstanceNames()
        {
            var names = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            using (var c = Command("SELECT id,name FROM perf_instance;"))
            using (var r = c.ExecuteReader())
                while (r.Read()) names[r.GetString(1)] = r.GetInt64(0);
            return names;
        }

        internal long AddPerfInstance(SqliteTransaction tx, string name)
        {
            using (var c = Command("INSERT OR IGNORE INTO perf_instance(name) VALUES(@n);", tx)) { c.Parameters.AddWithValue("@n", name); c.ExecuteNonQuery(); }
            using (var c = Command("SELECT id FROM perf_instance WHERE name=@n;", tx)) { c.Parameters.AddWithValue("@n", name); return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture); }
        }

        /// <summary>The newest sample of a server that a collection saw, whatever was applied (the age that the status shows).</summary>
        internal void SaveCounterNewest(SqliteTransaction tx, string server, long ms)
        {
            string key = CounterNewestPrefix + server.ToLowerInvariant();
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value WHERE CAST(value AS INTEGER)<CAST(excluded.value AS INTEGER);", tx))
            {
                c.Parameters.AddWithValue("@k", key); c.Parameters.AddWithValue("@v", ms.ToString(CultureInfo.InvariantCulture));
                c.ExecuteNonQuery();
            }
        }

        internal const string CounterNewestPrefix = "counters_newest:", CounterGapPrefix = "counters_gap:", CounterNamesPrefix = "counters_names:", CounterBasisPrefix = "counters_basis:";

        /// <summary>The translation of the names of a server that a collection kept (the text CounterNameTables.Export wrote); null when none.</summary>
        internal string CounterNames(string server)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;"))
            {
                c.Parameters.AddWithValue("@k", CounterNamesPrefix + server.ToLowerInvariant());
                object value = c.ExecuteScalar();
                return value == null || value is DBNull ? null : Convert.ToString(value, CultureInfo.InvariantCulture);
            }
        }

        internal void SaveCounterNames(SqliteTransaction tx, string server, string text)
        {
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
            {
                c.Parameters.AddWithValue("@k", CounterNamesPrefix + server.ToLowerInvariant()); c.Parameters.AddWithValue("@v", text);
                c.ExecuteNonQuery();
            }
        }

        /// <summary>How the last collection that said it read the files of a server (name tables, columns matched, permissions); null when none did.</summary>
        internal string CounterBasis(string server)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;"))
            {
                c.Parameters.AddWithValue("@k", CounterBasisPrefix + server.ToLowerInvariant());
                object value = c.ExecuteScalar();
                return value == null || value is DBNull ? null : Convert.ToString(value, CultureInfo.InvariantCulture);
            }
        }

        internal void SaveCounterBasis(SqliteTransaction tx, string server, string text)
        {
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
            {
                c.Parameters.AddWithValue("@k", CounterBasisPrefix + server.ToLowerInvariant()); c.Parameters.AddWithValue("@v", text);
                c.ExecuteNonQuery();
            }
        }

        /// <summary>What the last collection that said it recorded about the planned counters without a column on a server; null when none did.</summary>
        internal string CounterGap(string server)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;"))
            {
                c.Parameters.AddWithValue("@k", CounterGapPrefix + server.ToLowerInvariant());
                object value = c.ExecuteScalar();
                return value == null || value is DBNull ? null : Convert.ToString(value, CultureInfo.InvariantCulture);
            }
        }

        internal void SaveCounterGap(SqliteTransaction tx, string server, string text)
        {
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
            {
                c.Parameters.AddWithValue("@k", CounterGapPrefix + server.ToLowerInvariant()); c.Parameters.AddWithValue("@v", text);
                c.ExecuteNonQuery();
            }
        }

        internal long CountPerfMinutes(SqliteTransaction tx, string server, long fromMs, long toMs)
        {
            using (var c = Command("SELECT COUNT(*) FROM perf_minute WHERE server=@s AND hour_ms>=@a AND hour_ms<@b;", tx))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@a", fromMs); c.Parameters.AddWithValue("@b", toMs);
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            }
        }

        /// <summary>The 60 samples of an hour of one series; the samples already stored (the other file of an hour that two files share) are kept where this one has none.</summary>
        internal void WritePerfMinute(SqliteTransaction tx, long hourMs, string server, int counter, long instance, float[] values)
        {
            var merged = (float[])values.Clone();
            using (var c = Command("SELECT samples FROM perf_minute WHERE hour_ms=@h AND server=@s AND counter=@c AND instance=@i;", tx))
            {
                c.Parameters.AddWithValue("@h", hourMs); c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@c", (long)counter); c.Parameters.AddWithValue("@i", instance);
                var old = c.ExecuteScalar() as byte[];
                if (old != null && old.Length == 240)
                    for (int i = 0; i < 60; i++)
                        if (float.IsNaN(merged[i])) merged[i] = BitConverter.ToSingle(old, i * 4);
            }
            var bytes = new byte[240];
            for (int i = 0; i < 60; i++) BitConverter.GetBytes(merged[i]).CopyTo(bytes, i * 4);
            using (var c = Command("INSERT INTO perf_minute(hour_ms,server,counter,instance,samples) VALUES(@h,@s,@c,@i,@b) ON CONFLICT(hour_ms,server,counter,instance) DO UPDATE SET samples=excluded.samples;", tx))
            {
                c.Parameters.AddWithValue("@h", hourMs); c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@c", (long)counter); c.Parameters.AddWithValue("@i", instance);
                c.Parameters.Add("@b", SqliteType.Blob).Value = bytes;
                c.ExecuteNonQuery();
            }
        }
    }
}
