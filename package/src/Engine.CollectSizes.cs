// =============================================================================
//  Exchange Log Report - engine, collection of the sizes of the queue database and of the mailbox databases
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The size of a file of a server and the free space of its volume, read from the administrative share of the server. One function serves every file:
//  SizeProbe.
//    - A path is accepted only as a local absolute path (one drive letter, a colon, a backslash). The share path is built here from the configured server
//      name and the drive letter; no host name is ever taken from a value.
//    - The size is the one of the DIRECTORY ENTRY of the file (FindFirstFileW). The file is never opened: no API of SizeProbe opens a file.
//    - The free and the total space are those of the volume of the FOLDER (GetDiskFreeSpaceEx on the folder path: behind a mount point the folder gives the
//      volume that is mounted there).
//    - The volume has a key, the serial number that the server gives it (GetVolumeInformation on the root of the volume that holds the folder: the share of the
//      drive, or a volume mounted in a folder; a link below that root may lead to another volume, which the total space of the folder tells), so that two files
//      of one server that are on one volume are given one reading and one key, whatever they were read a moment apart. The serial number is stored, no path is.
//    - Every folder of the path is looked at once: a mount point or a junction is resolved by the server itself and stays on that server; any other reparse
//      point is refused.
//  A server is asked once for each run (one task per server, under a time limit); a failure is a message, never an exception of the collection. What is
//  stored is numbers, the configured server name and the name of the file or of the database: size_hour (the queue database, one row per server and hour) and
//  database_size_day (each mailbox database, one row per server, database and day, with the space of the volume of its file and of the volume of its logs).
//  No path is stored. A mailbox database is its .edb file, whose size is the one of its directory entry; its log folder is not listed, only the volume of the
//  folder is read.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>A mailbox database of a server: its name, its file and the folder of its logs, as the server writes them (local absolute paths).</summary>
    public sealed class SizeDatabase
    {
        public string Name, Edb, Logs;
    }

    /// <summary>What a collection asks of one server: the folder (or the file) of its queue database and its mailbox databases, as the server writes them, with the switch of each.</summary>
    public sealed class SizeRequest
    {
        public string Server;
        public string QueueDatabasePath;
        public SizeDatabase[] Databases = new SizeDatabase[0];
        public bool Queue = true, DatabaseSizes;
    }

    /// <summary>What a collection of sizes did: the messages for the log (LEVEL|text) and the counts.</summary>
    public sealed class SizeRun
    {
        public readonly List<string> Messages = new List<string>();
        /// <summary>Servers whose queue database was measured, servers that had a database measured, databases measured, and rows written.</summary>
        public int QueueServers, DatabaseServers, Databases;
        public long Rows;
        /// <summary>Servers asked and servers that gave nothing.</summary>
        public int Asked, Failed;
    }

    /// <summary>The path of a file or folder as the server writes it, after the check.</summary>
    internal sealed class SizePath
    {
        public char Drive;
        public string[] Parts;
        public string Local;
        public string Leaf { get { return Parts.Length == 0 ? null : Parts[Parts.Length - 1]; } }
        public static string Build(char drive, string[] parts) { return parts.Length == 0 ? drive + @":\" : drive + @":\" + string.Join(@"\", parts); }
        public static SizePath Of(char drive, IEnumerable<string> parts)
        {
            var list = parts.ToArray();
            return new SizePath { Drive = drive, Parts = list, Local = Build(drive, list) };
        }
        public SizePath Parent() { return Of(Drive, Parts.Take(Parts.Length - 1)); }
    }

    /// <summary>The directory entry of one name: found or not, its attributes, its reparse tag and its length, or the Windows error that stopped the read.</summary>
    internal struct SizeEntry
    {
        public bool Found;
        public int Error;
        public uint Attributes, Tag;
        public long Length;
        public string Name;
        public bool IsDirectory { get { return (Attributes & 0x10) != 0; } }
        public bool IsReparse { get { return (Attributes & 0x400) != 0; } }
    }

    /// <summary>The check of a path and the reads of the size of a file and of the free space of a volume. Nothing here opens a file.</summary>
    public static class SizeProbe
    {
        /// <summary>Longest value accepted, in characters (below MAX_PATH, so that the name of the file and the share fit).</summary>
        public const int MaxPathLength = 240;
        public const string QueueFile = SizeKinds.QueueFile;
        /// <summary>Databases of one server that are measured; the others are named in one warning.</summary>
        public const int MaxDatabasesPerServer = 100;
        /// <summary>Longest name of a database that is kept, in characters.</summary>
        public const int MaxNameLength = 64;
        /// <summary>Longest time the servers are given for all their sizes in one run, in milliseconds (tests lower it).</summary>
        internal static int ServerTimeLimitMs = 30000;
        /// <summary>Tests: the folder that stands for the administrative share of a drive of a server, with {server} and {drive} in it (null: \\server\X$, or X: for this computer).</summary>
        internal static string ShareTemplate;
        /// <summary>Tests: the name of this computer.</summary>
        internal static string MachineName = Environment.MachineName;

        const uint ReparseMountPoint = 0xA0000003u;
        const int ErrorFileNotFound = 2, ErrorPathNotFound = 3, ErrorAccessDenied = 5, ErrorBadNetName = 67;
        // A refusal of the path itself: the codes below are not Windows errors.
        internal const int ProblemReparse = -1, ProblemNotDirectory = -2, ProblemNotFile = -3, ProblemName = -4, ProblemServer = -5;
        // The Windows errors that say the server cannot be reached at all: the other reads of the run are not tried.
        static readonly int[] NetworkErrors = { 53, 59, 64, 121, 1203, 1219, 1222, 1225, 1231, 1326 };
        static readonly string[] DeviceNames = { "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9" };

        // ------------------------------------------------------------------ the check of a path

        /// <summary>
        /// A local absolute path (one drive letter, a colon, a backslash) as the canonical text (drive in capitals, no trailing backslash but the root's), or null
        /// with the reason in problem: Empty, TooLong, ControlCharacter, DevicePrefix, Unc, ForwardSlash, Wildcard, NotLocalAbsolute, Colon, Parent, EmptyComponent,
        /// InvalidCharacter, Component. A value that names a share, a device, a stream, a parent folder or a pattern is never accepted.
        /// </summary>
        public static string CheckPath(string value, out string problem)
        {
            var parsed = Parse(value, out problem);
            return parsed == null ? null : parsed.Local;
        }

        internal static SizePath Parse(string value, out string problem)
        {
            problem = null;
            string text = value == null ? "" : value.Trim();
            if (text.Length == 0) { problem = "Empty"; return null; }
            if (text.Length > MaxPathLength) { problem = "TooLong"; return null; }
            foreach (char c in text)
                if (c < 0x20 || c == 0x7F || (c >= 0x80 && c <= 0x9F) || c == '\u2028' || c == '\u2029') { problem = "ControlCharacter"; return null; }
            if (text.StartsWith(@"\\?\", StringComparison.Ordinal) || text.StartsWith(@"\\.\", StringComparison.Ordinal)) { problem = "DevicePrefix"; return null; }
            if (text.StartsWith(@"\\", StringComparison.Ordinal)) { problem = "Unc"; return null; }
            if (text.IndexOf('/') >= 0) { problem = "ForwardSlash"; return null; }
            if (text.IndexOfAny(new[] { '*', '?' }) >= 0) { problem = "Wildcard"; return null; }
            if (text.Length < 3 || !IsDriveLetter(text[0]) || text[1] != ':' || text[2] != '\\') { problem = "NotLocalAbsolute"; return null; }
            if (text.IndexOf(':', 2) >= 0) { problem = "Colon"; return null; }
            if (text.Contains("..")) { problem = "Parent"; return null; }
            string rest = text.Substring(3);
            if (rest.EndsWith(@"\", StringComparison.Ordinal)) rest = rest.Substring(0, rest.Length - 1);
            var parts = rest.Length == 0 ? new string[0] : rest.Split('\\');
            foreach (string part in parts)
            {
                if (part.Length == 0) { problem = "EmptyComponent"; return null; }
                if (part.IndexOfAny(new[] { '<', '>', '"', '|' }) >= 0) { problem = "InvalidCharacter"; return null; }
                if (part == "." || part.EndsWith(" ", StringComparison.Ordinal) || part.EndsWith(".", StringComparison.Ordinal)) { problem = "Component"; return null; }
                int dot = part.IndexOf('.');
                if (DeviceNames.Contains(dot < 0 ? part : part.Substring(0, dot).TrimEnd(), StringComparer.OrdinalIgnoreCase)) { problem = "Component"; return null; }
            }
            return SizePath.Of(char.ToUpperInvariant(text[0]), parts);
        }

        static bool IsDriveLetter(char c) { return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'); }

        /// <summary>The name of a database as it is kept: not empty, at most MaxNameLength characters, no control character.</summary>
        public static bool CheckName(string name)
        {
            string text = name == null ? "" : name.Trim();
            if (text.Length == 0 || text.Length > MaxNameLength) return false;
            foreach (char c in text) if (c < 0x20 || c == 0x7F || (c >= 0x80 && c <= 0x9F) || c == '\u2028' || c == '\u2029') return false;
            return true;
        }

        /// <summary>A configured server name that can be put in a share path: letters, digits, '.', '-' and '_', at most 255 characters.</summary>
        public static bool CheckServerName(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length > 255) return false;
            if (!(char.IsAsciiLetterOrDigit(name[0]) || name[0] == '_')) return false;
            foreach (char c in name) if (!(char.IsAsciiLetterOrDigit(c) || c == '.' || c == '-' || c == '_')) return false;
            return true;
        }

        static bool IsThisComputer(string server)
        {
            string me = MachineName;
            if (string.IsNullOrEmpty(me)) return false;
            if (string.Equals(server, me, StringComparison.OrdinalIgnoreCase)) return true;
            int dot = server.IndexOf('.');
            return dot > 0 && string.Equals(server.Substring(0, dot), me, StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>The administrative share of a drive of a configured server (\\server\X$), or the drive itself for this computer; tests replace it.</summary>
        internal static string Root(string server, char drive)
        {
            var template = ShareTemplate;
            if (template != null) return template.Replace("{server}", server).Replace("{drive}", drive.ToString()).TrimEnd('\\');
            if (IsThisComputer(server)) return drive + ":";
            return @"\\" + server + @"\" + drive + "$";
        }

        /// <summary>The path to read a name of a server by: the root of its share and the parts.</summary>
        internal static string Share(string server, SizePath path)
        {
            string root = Root(server, path.Drive);
            return path.Parts.Length == 0 ? root + @"\" : root + @"\" + string.Join(@"\", path.Parts);
        }

        /// <summary>The queue database as a file: the value names mail.que (in any letter case) or the folder that holds it. Null, with the reason, when the value is refused.</summary>
        internal static SizePath QueueDatabaseFile(string value, out string problem)
        {
            var parsed = Parse(value, out problem);
            if (parsed == null) return null;
            if (parsed.Parts.Length > 0 && string.Equals(parsed.Leaf, QueueFile, StringComparison.OrdinalIgnoreCase))
                return SizePath.Of(parsed.Drive, parsed.Parts.Take(parsed.Parts.Length - 1).Concat(new[] { QueueFile }));
            return SizePath.Of(parsed.Drive, parsed.Parts.Concat(new[] { QueueFile }));
        }

        /// <summary>The file of a mailbox database: a local absolute path whose last name ends in .edb, in any letter case. Null, with the reason, when the value is refused.</summary>
        internal static SizePath DatabaseFile(string value, out string problem)
        {
            var parsed = Parse(value, out problem);
            if (parsed == null) return null;
            if (parsed.Parts.Length == 0 || parsed.Leaf.Length <= 4 || !parsed.Leaf.EndsWith(".edb", StringComparison.OrdinalIgnoreCase)) { problem = "NotDatabaseFile"; return null; }
            return parsed;
        }

        /// <summary>The file of a mailbox database as the canonical local path, or null with the reason: the value must be a local absolute path whose last name ends in .edb.</summary>
        public static string CheckDatabaseFile(string value, out string problem)
        {
            var parsed = DatabaseFile(value, out problem);
            return parsed == null ? null : parsed.Local;
        }

        /// <summary>The documented default folder of the queue database, under the installation folder of Exchange; null when the installation folder is not accepted.</summary>
        public static string DefaultQueueFolder(string installFolder)
        {
            string problem;
            var install = Parse(installFolder, out problem);
            return install == null ? null : SizePath.Build(install.Drive, install.Parts.Concat(new[] { "TransportRoles", "data", "Queue" }).ToArray());
        }

        /// <summary>
        /// The configuration file of a service in the Bin folder of the installation of Exchange, as the share of the server gives it, after the same checks as any
        /// other path (the folders, the entry, a length of at most maxBytes). Null, with the reason, when it cannot be read.
        /// </summary>
        public static string ConfigurationFile(string server, string installFolder, string fileName, long maxBytes, out string problem)
        {
            problem = null;
            if (!CheckServerName(server)) { problem = Reason(ProblemServer); return null; }
            string why;
            var install = Parse(installFolder, out why);
            if (install == null) { problem = why; return null; }
            var file = SizePath.Of(install.Drive, install.Parts.Concat(new[] { "Bin", fileName }));
            int error;
            long length = new ServerProbe(server).Length(file, out error);
            if (length < 0) { problem = Reason(error); return null; }
            if (length > maxBytes) { problem = "TooLarge"; return null; }
            return Share(server, file);
        }

        // ------------------------------------------------------------------ the reads (directory entries and volumes: no file is opened)

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FindData
        {
            public uint Attributes;
            public uint CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
            public uint SizeHigh, SizeLow, Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string FileName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string AlternateName;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileW(string name, out FindData data);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool FindClose(IntPtr handle);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool GetDiskFreeSpaceExW(string directory, out ulong freeToCaller, out ulong total, out ulong totalFree);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool GetVolumeInformationW(string root, IntPtr volumeName, uint volumeNameSize, out uint serial, IntPtr maxComponent, IntPtr flags, IntPtr fileSystemName, uint fileSystemNameSize);

        /// <summary>The prefix that lifts the length limit of a path.</summary>
        static string Extended(string path)
        {
            if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path;
            return path.StartsWith(@"\\", StringComparison.Ordinal) ? @"\\?\UNC\" + path.Substring(2) : @"\\?\" + path;
        }

        /// <summary>The directory entry of one name: what the listing of its folder says, read without opening it.</summary>
        internal static SizeEntry Entry(string path)
        {
            var entry = new SizeEntry();
            FindData data;
            IntPtr handle = FindFirstFileW(Extended(path.TrimEnd('\\')), out data);
            if (handle == new IntPtr(-1)) { entry.Error = Marshal.GetLastWin32Error(); return entry; }
            FindClose(handle);
            entry.Found = true;
            entry.Attributes = data.Attributes;
            entry.Tag = (data.Attributes & 0x400) != 0 ? data.Reserved0 : 0;
            entry.Length = ((long)data.SizeHigh << 32) | data.SizeLow;
            entry.Name = data.FileName;
            return entry;
        }

        /// <summary>The free and the total space of the volume that holds a folder (the folder, not the drive root: a volume mounted in a folder answers for itself). Null, with the error, when it cannot be read.</summary>
        internal static long[] Volume(string folder, out int error)
        {
            error = 0;
            string path = folder.EndsWith(@"\", StringComparison.Ordinal) ? folder : folder + @"\";
            ulong free, total, totalFree;
            if (!GetDiskFreeSpaceExW(path.Length < 248 ? path : Extended(path), out free, out total, out totalFree)) { error = Marshal.GetLastWin32Error(); return null; }
            return new long[] { (long)Math.Min(totalFree, (ulong)long.MaxValue), (long)Math.Min(total, (ulong)long.MaxValue) };
        }

        /// <summary>The serial number the server gives to the volume that holds a folder (a volume mounted in a folder answers for itself); -1 when it cannot be read. It tells which folders share a volume and is not kept as an identity of anything else.</summary>
        internal static long VolumeSerial(string folder)
        {
            string path = folder.EndsWith(@"\", StringComparison.Ordinal) ? folder : folder + @"\";
            uint serial;
            if (!GetVolumeInformationW(path.Length < 248 ? path : Extended(path), IntPtr.Zero, 0, out serial, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 0)) return -1;
            return serial;
        }

        /// <summary>The words that say why a read failed: the Windows error is a number, never a message in the language of the server.</summary>
        internal static string Reason(int error)
        {
            switch (error)
            {
                case ProblemReparse: return "ReparsePoint";
                case ProblemNotDirectory: return "NotAFolder";
                case ProblemNotFile: return "NotAFile";
                case ProblemName: return "NameMismatch";
                case ProblemServer: return "BadServerName";
                case ErrorFileNotFound: case ErrorPathNotFound: return "NotFound";
                case ErrorAccessDenied: return "AccessDenied";
                default: return "Windows error " + error.ToString(CultureInfo.InvariantCulture);
            }
        }

        /// <summary>
        /// The verdict on the directory entry of a folder of a path: 0, or the reason it is refused. A mount point or a junction (tag 0xA0000003) is resolved by the
        /// server itself and stays on that server; every other reparse point (a symbolic link may name another server) is refused.
        /// </summary>
        internal static int FolderState(SizeEntry entry)
        {
            if (!entry.Found) return entry.Error == 0 ? ErrorPathNotFound : entry.Error;
            if (!entry.IsDirectory) return ProblemNotDirectory;
            if (entry.IsReparse && entry.Tag != ReparseMountPoint) return ProblemReparse;
            return 0;
        }

        /// <summary>The verdict on the directory entry of the file: 0, or the reason it is refused (not there, a folder, a reparse point of any kind, another name than the one asked).</summary>
        internal static int FileState(SizeEntry entry, string leaf)
        {
            if (!entry.Found) return entry.Error == 0 ? ErrorFileNotFound : entry.Error;
            if (entry.IsDirectory) return ProblemNotFile;
            if (entry.IsReparse) return ProblemReparse;
            if (!string.Equals(entry.Name, leaf, StringComparison.OrdinalIgnoreCase)) return ProblemName;
            return 0;
        }

        /// <summary>What one server answers in one run: each folder and each volume is read once.</summary>
        internal sealed class ServerProbe
        {
            readonly string _server;
            readonly Dictionary<string, int> _folders = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            readonly Dictionary<string, long[]> _volumes = new Dictionary<string, long[]>(StringComparer.OrdinalIgnoreCase);
            // The volumes of the run by their serial number: the folders of one volume are given the one reading.
            readonly Dictionary<long, long[]> _bySerial = new Dictionary<long, long[]>();
            // The folders of a path that are links (a mount point or a junction), and the serial number of each folder that was asked whether it is the root of a volume (-1: it is not).
            readonly HashSet<string> _links = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            readonly Dictionary<string, long> _roots = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            // The drives whose administrative share does not exist on the server (error 67): nothing else is asked of them in this run.
            readonly Dictionary<char, int> _drives = new Dictionary<char, int>();
            /// <summary>The Windows error that made the server unreachable (the other reads are not tried), or 0.</summary>
            public int Dead;

            public ServerProbe(string server) { _server = server; }

            public bool Reachable { get { return Dead == 0; } }

            void Note(int error, char drive) { if (Dead == 0 && Array.IndexOf(NetworkErrors, error) >= 0) Dead = error; else if (error == ErrorBadNetName) _drives[drive] = error; }

            /// <summary>0 when every folder of the path exists and none is a reparse point that the server does not resolve itself; else the reason.</summary>
            public int CheckFolder(SizePath folder)
            {
                if (!CheckServerName(_server)) return ProblemServer;
                int shareError;
                if (_drives.TryGetValue(folder.Drive, out shareError)) return shareError;
                for (int i = 1; i <= folder.Parts.Length; i++)
                {
                    var step = SizePath.Of(folder.Drive, folder.Parts.Take(i));
                    int state;
                    if (!_folders.TryGetValue(step.Local, out state))
                    {
                        if (Dead != 0) return Dead;
                        var entry = Entry(Share(_server, step));
                        state = FolderState(entry);
                        if (entry.Found && entry.IsReparse) _links.Add(step.Local);
                        Note(state, step.Drive);
                        _folders[step.Local] = state;
                    }
                    if (state != 0) return state;
                }
                return 0;
            }

            /// <summary>The size of the file of a path, from its directory entry; -1, with the reason in error, when it cannot be read.</summary>
            public long Length(SizePath file, out int error)
            {
                error = CheckFolder(file.Parent());
                if (error != 0) return -1;
                var entry = Entry(Share(_server, file));
                error = FileState(entry, file.Leaf);
                Note(error, file.Drive);
                return error == 0 ? entry.Length : -1;
            }

            /// <summary>
            /// The free space, the total space and the key of the volume of a folder (the serial number of the volume, -1 when it cannot be read); null, with the reason in error,
            /// when the folder or its volume cannot be read. The folders that the server says are on one volume get the same reading, made once for the run.
            /// </summary>
            public long[] Space(SizePath folder, out int error)
            {
                error = CheckFolder(folder);
                if (error != 0) return null;
                long[] volume;
                if (_volumes.TryGetValue(folder.Local, out volume)) return volume;
                string path = Share(_server, folder);
                // The volume of a folder is the one of its nearest parent that is the root of a volume (the share of the drive, or a volume mounted in a folder). A link below that
                // parent may lead to another volume: the total space of the folder itself then has to be the one of that volume, or the volume has no key.
                long serial = -1;
                int rootAt = -1;
                string rootPath = null;
                for (int i = folder.Parts.Length; i >= 0 && serial < 0; i--)
                {
                    var step = SizePath.Of(folder.Drive, folder.Parts.Take(i));
                    string stepPath = Share(_server, step);
                    long known;
                    if (!_roots.TryGetValue(step.Local, out known)) _roots[step.Local] = known = SizeProbe.VolumeSerial(stepPath);
                    if (known >= 0) { serial = known; rootAt = i; rootPath = stepPath; }
                }
                if (serial < 0 && ShareTemplate != null)
                {
                    rootPath = System.IO.Path.GetPathRoot(path);
                    serial = SizeProbe.VolumeSerial(rootPath);
                    rootAt = 0;
                }
                if (serial >= 0)
                {
                    long[] shared;
                    if (!_bySerial.TryGetValue(serial, out shared))
                    {
                        var rootRead = SizeProbe.Volume(rootPath, out error);
                        if (rootRead != null) _bySerial[serial] = shared = new long[] { rootRead[0], rootRead[1], serial };
                    }
                    bool linked = false;
                    for (int i = rootAt + 1; i <= folder.Parts.Length && !linked; i++) linked = _links.Contains(SizePath.Of(folder.Drive, folder.Parts.Take(i)).Local);
                    if (shared != null && !linked) { _volumes[folder.Local] = shared; return shared; }
                    if (shared != null)
                    {
                        var own = SizeProbe.Volume(path, out error);
                        if (own != null && own[1] == shared[1]) { _volumes[folder.Local] = shared; return shared; }
                        if (own != null) { volume = new long[] { own[0], own[1], -1 }; _volumes[folder.Local] = volume; return volume; }
                    }
                }
                var read = SizeProbe.Volume(path, out error);
                if (read == null) Note(error, folder.Drive);
                else volume = new long[] { read[0], read[1], -1 };
                _volumes[folder.Local] = volume;
                return volume;
            }
        }
    }

    /// <summary>The reading of the sizes of a collection, and what it stores.</summary>
    public static class SizeCollector
    {
        /// <summary>Tests: the servers asked since the process started.</summary>
        internal static int Asked;
        /// <summary>Tests: when set, a server is read only once it is signalled (a server that does not answer).</summary>
        internal static ManualResetEventSlim Gate;

        /// <summary>What one server gave: the queue database, the databases and the messages.</summary>
        sealed class Reading
        {
            public string Server;
            public bool QueueRead;
            public long QueueBytes;
            public long[] QueueSpace;
            public readonly List<DatabaseReading> Databases = new List<DatabaseReading>();
            public readonly List<string> Messages = new List<string>();
        }

        sealed class DatabaseReading
        {
            public string Name;
            public long Bytes;
            public long[] Space, LogSpace;
        }

        /// <summary>A text that came from the server or from a file, made safe for a line of the log: control characters are replaced and its length is capped.</summary>
        static string Plain(string text, int cap)
        {
            var b = new StringBuilder();
            foreach (char c in text ?? "")
            {
                if (b.Length >= cap) { b.Append("..."); break; }
                b.Append(c < 0x20 || c == 0x7F || (c >= 0x80 && c <= 0x9F) || c == '\u2028' || c == '\u2029' ? '?' : c);
            }
            return b.ToString();
        }

        static void MeasureQueue(SizeRequest request, SizeProbe.ServerProbe probe, string server, Reading reading)
        {
            if (string.IsNullOrWhiteSpace(request.QueueDatabasePath))
            {
                reading.Messages.Add("INFO|" + server + ": the folder of the transport queue database is not known, so its size is not read. Run -Mode Discover.");
                return;
            }
            string problem;
            var file = SizeProbe.QueueDatabaseFile(request.QueueDatabasePath, out problem);
            if (file == null)
            {
                reading.Messages.Add("WARN|" + server + ": the path of the transport queue database was refused (" + problem + "): '" + Plain(request.QueueDatabasePath, 120) + "'. Its size is not read; run -Mode Discover again.");
                return;
            }
            int error;
            long bytes = probe.Length(file, out error);
            if (bytes < 0)
            {
                reading.Messages.Add("WARN|" + server + ": the size of mail.que was not read (" + SizeProbe.Reason(probe.Reachable ? error : probe.Dead) + ")." + (probe.Reachable ? "" : " Nothing else is read from this server in this run."));
                return;
            }
            reading.QueueRead = true;
            reading.QueueBytes = bytes;
            reading.QueueSpace = probe.Space(file.Parent(), out error);
        }

        static void MeasureDatabases(SizeRequest request, SizeProbe.ServerProbe probe, string server, HashSet<string> done, Reading reading)
        {
            var list = (request.Databases ?? new SizeDatabase[0]).Where(d => d != null && !string.IsNullOrWhiteSpace(d.Name)).OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase).ToList();
            if (list.Count == 0) { if (done.Count == 0) reading.Messages.Add("INFO|" + server + ": the databases of the server are not known, so their size is not read. Run -Mode Discover."); return; }
            if (list.Count > SizeProbe.MaxDatabasesPerServer)
            {
                reading.Messages.Add("WARN|" + server + ": " + (list.Count - SizeProbe.MaxDatabasesPerServer).ToString(CultureInfo.InvariantCulture) + " database(s) beyond the first " + SizeProbe.MaxDatabasesPerServer.ToString(CultureInfo.InvariantCulture) + " are not measured.");
                list = list.Take(SizeProbe.MaxDatabasesPerServer).ToList();
            }
            var failed = new List<string>();
            foreach (var database in list)
            {
                if (!probe.Reachable) break;
                if (done.Contains(database.Name.Trim())) continue;
                if (!SizeProbe.CheckName(database.Name)) { failed.Add(Plain(database.Name, 40) + " (BadName)"); continue; }
                string problem;
                var edb = SizeProbe.DatabaseFile(database.Edb, out problem);
                if (edb == null) { failed.Add(Plain(database.Name, 40) + " (" + problem + ")"); continue; }
                int error;
                long bytes = probe.Length(edb, out error);
                if (bytes < 0) { failed.Add(Plain(database.Name, 40) + " (" + SizeProbe.Reason(probe.Reachable ? error : probe.Dead) + ")"); continue; }
                var read = new DatabaseReading { Name = database.Name.Trim(), Bytes = bytes, Space = probe.Space(edb.Parent(), out error) };
                if (!string.IsNullOrWhiteSpace(database.Logs))
                {
                    var logs = SizeProbe.Parse(database.Logs, out problem);
                    if (logs != null) read.LogSpace = probe.Space(logs, out error);
                }
                reading.Databases.Add(read);
            }
            if (failed.Count > 0)
                reading.Messages.Add("WARN|" + server + ": " + failed.Count.ToString(CultureInfo.InvariantCulture) + " database(s) were not measured: " + string.Join(", ", failed.Take(3)) + (failed.Count > 3 ? ", ..." : "") + ".");
        }

        /// <summary>Reads what one server is asked for; every failure is a message of the reading. The databases that have their row of the day (done) are not read again.</summary>
        static Reading Measure(SizeRequest request, HashSet<string> done)
        {
            var reading = new Reading { Server = request.Server };
            Interlocked.Increment(ref Asked);
            var gate = Gate;
            if (gate != null) gate.Wait();
            var probe = new SizeProbe.ServerProbe(request.Server);
            string server = Plain(request.Server, 80);
            if (request.Queue) MeasureQueue(request, probe, server, reading);
            if (request.DatabaseSizes && probe.Reachable) MeasureDatabases(request, probe, server, done, reading);
            if (!probe.Reachable && !reading.Messages.Any(m => m.Contains("Nothing else is read")))
                reading.Messages.Add("WARN|" + server + ": the share of the server cannot be reached for the sizes (" + SizeProbe.Reason(probe.Dead) + "). Nothing else is read from it in this run.");
            return reading;
        }

        /// <summary>
        /// Reads the sizes the requests ask for, one task for each server under a time limit, and stores them: the queue database under the hour of nowMs (a second
        /// reading of the same hour replaces the first), each mailbox database under the day of nowMs (a database that has its row of the day is not read again).
        /// The collection goes on whatever a server answers.
        /// </summary>
        public static SizeRun Collect(Store store, SizeRequest[] requests, long nowMs)
        {
            var run = new SizeRun();
            long hour = Store.FloorHour(nowMs), day = nowMs - ((nowMs % Store.RetentionDayMs + Store.RetentionDayMs) % Store.RetentionDayMs);
            var work = (requests ?? new SizeRequest[0]).Where(r => r != null && !string.IsNullOrWhiteSpace(r.Server) && (r.Queue || r.DatabaseSizes)).ToList();
            var done = work.Any(r => r.DatabaseSizes) ? store.DatabasesOfDay(day) : new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);
            var tasks = new List<Task<Reading>>();
            foreach (var request in work)
            {
                var r = request;
                HashSet<string> already;
                if (!done.TryGetValue(r.Server, out already)) already = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                tasks.Add(Task.Factory.StartNew(() => Measure(r, already), CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default));
            }
            run.Asked = work.Count;
            var clock = Stopwatch.StartNew();
            var readings = new List<Reading>();
            for (int i = 0; i < tasks.Count; i++)
            {
                int wait = (int)Math.Max(0, SizeProbe.ServerTimeLimitMs - clock.ElapsedMilliseconds);
                try
                {
                    if (tasks[i].Wait(wait)) readings.Add(tasks[i].Result);
                    else { run.Failed++; run.Messages.Add("WARN|" + Plain(work[i].Server, 80) + ": the sizes were not read within " + (SizeProbe.ServerTimeLimitMs / 1000.0).ToString("0.#", CultureInfo.InvariantCulture) + " s."); }
                }
                catch (AggregateException error)
                {
                    run.Failed++;
                    run.Messages.Add("WARN|" + Plain(work[i].Server, 80) + ": the sizes could not be read (" + error.GetBaseException().GetType().Name + ").");
                }
            }
            using (var tx = store.Begin())
            {
                foreach (var reading in readings)
                {
                    run.Messages.AddRange(reading.Messages);
                    if (reading.QueueRead)
                    {
                        store.SaveQueueDatabaseSize(tx, hour, reading.Server, reading.QueueBytes, reading.QueueSpace);
                        run.QueueServers++; run.Rows++;
                    }
                    foreach (var database in reading.Databases)
                    {
                        store.SaveDatabaseSize(tx, day, reading.Server, database.Name, database.Bytes, database.Space, database.LogSpace);
                        run.Databases++; run.Rows++;
                    }
                    if (reading.Databases.Count > 0) run.DatabaseServers++;
                    if (!reading.QueueRead && reading.Databases.Count == 0 && reading.Messages.Any(m => m.StartsWith("WARN|", StringComparison.Ordinal))) run.Failed++;
                }
                tx.Commit();
            }
            return run;
        }
    }

    public sealed partial class Store
    {
        /// <summary>The size of the queue database of a server at an hour, with the free and the total space of its volume (null: not read).</summary>
        internal void SaveQueueDatabaseSize(SqliteTransaction tx, long hourMs, string server, long bytes, long[] space)
        {
            using (var c = Command("INSERT OR REPLACE INTO size_hour(hour_ms, server, kind, name, bytes, volume_free, volume_total, volume_key) VALUES(@h, @s, @k, @n, @b, @f, @t, @v);", tx))
            {
                c.Parameters.AddWithValue("@h", hourMs);
                c.Parameters.AddWithValue("@s", server);
                c.Parameters.AddWithValue("@k", SizeKinds.Queue);
                c.Parameters.AddWithValue("@n", SizeKinds.QueueFile);
                c.Parameters.AddWithValue("@b", bytes);
                c.Parameters.AddWithValue("@f", space == null ? DBNull.Value : (object)space[0]);
                c.Parameters.AddWithValue("@t", space == null ? DBNull.Value : (object)space[1]);
                c.Parameters.AddWithValue("@v", VolumeKey(space));
                c.ExecuteNonQuery();
            }
        }

        /// <summary>The key of the volume of a reading of the space (NULL when the server gave none).</summary>
        static object VolumeKey(long[] space) { return space != null && space.Length > 2 && space[2] >= 0 ? (object)space[2] : DBNull.Value; }

        /// <summary>The size of a database of a server on a day, with the space of the volume of its file and of the volume of its logs (null: not read).</summary>
        internal void SaveDatabaseSize(SqliteTransaction tx, long dayMs, string server, string database, long bytes, long[] space, long[] logSpace)
        {
            using (var c = Command("INSERT OR REPLACE INTO database_size_day(day_ms, server, database, bytes, volume_free, volume_total, log_volume_free, log_volume_total, volume_key) VALUES(@d, @s, @n, @b, @f, @t, @lf, @lt, @v);", tx))
            {
                c.Parameters.AddWithValue("@d", dayMs);
                c.Parameters.AddWithValue("@s", server);
                c.Parameters.AddWithValue("@n", database);
                c.Parameters.AddWithValue("@b", bytes);
                c.Parameters.AddWithValue("@f", space == null ? DBNull.Value : (object)space[0]);
                c.Parameters.AddWithValue("@t", space == null ? DBNull.Value : (object)space[1]);
                c.Parameters.AddWithValue("@lf", logSpace == null ? DBNull.Value : (object)logSpace[0]);
                c.Parameters.AddWithValue("@lt", logSpace == null ? DBNull.Value : (object)logSpace[1]);
                c.Parameters.AddWithValue("@v", VolumeKey(space));
                c.ExecuteNonQuery();
            }
        }

        /// <summary>The databases of each server that already have their row of a day.</summary>
        internal Dictionary<string, HashSet<string>> DatabasesOfDay(long dayMs)
        {
            var result = new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);
            using (var c = Command("SELECT server, database FROM database_size_day WHERE day_ms=@d;"))
            {
                c.Parameters.AddWithValue("@d", dayMs);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        HashSet<string> names;
                        if (!result.TryGetValue(r.GetString(0), out names)) result[r.GetString(0)] = names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                        names.Add(r.GetString(1));
                    }
            }
            return result;
        }
    }
}
