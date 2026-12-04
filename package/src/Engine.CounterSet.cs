// =============================================================================
//  Exchange Log Report - engine, the definition of the collector set of the performance counters and the three blocks that create, check and remove it
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The tool creates nothing on an Exchange server. It prints text that an administrator pastes in Windows PowerShell on the server itself. Every character
//  of that text is a constant of this file or comes from the constants of Engine.CounterCatalogue.cs: no server name, no path of the configuration, no
//  value read from the data is ever put in it.
//
//    CounterSetDefinition   the complete definition of the collector set as the XML that "logman import" reads, one per role. The counters are not
//                           written here: the paths are generated from the list of Engine.CounterCatalogue.cs (CounterCatalogue.ForRole), so that the list
//                           exists in one place. What this file adds to a counter is the instance of its path, a constant of its kind.
//    CounterSetBlocks       the blocks: Create, Check, Remove (the set) and Remove (its folders), as the text of a Windows PowerShell 5.1 script
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace ExchangeLogReport
{
    /// <summary>The definition of the collector set of a role: its constants and the XML generated from the list of the counters.</summary>
    public static class CounterSetDefinition
    {
        /// <summary>A run lasts 59 minutes and a schedule starts one every hour: the one minute left is the margin that keeps the next start from being ignored.</summary>
        public const int RunSeconds = 3540;
        /// <summary>The seconds between two samples.</summary>
        public const int SampleSeconds = 60;
        /// <summary>The size at which a run stops (a guard: an hour is a few hundred kilobytes).</summary>
        public const int RunSizeLimitMB = 4;
        /// <summary>The data manager keeps at most this many run folders and this many megabytes in all, and deletes the oldest ones when a run stops.</summary>
        public const int MaxFolders = 72, MaxSizeMB = 64;
        /// <summary>One schedule for each hour of the day.</summary>
        public const int Schedules = 24;
        /// <summary>The date the schedules start from; read the same in both date orders.</summary>
        public const string StartDate = "1/1/2026";
        /// <summary>The description of the set; Windows writes it as the last field of the header of every file.</summary>
        public const string Description = "ExchangeLogReport performance counters. Remove: logman stop " + CounterSetNames.SetName + ", then logman delete " + CounterSetNames.SetName;
        /// <summary>The folder of the runs as the set stores it: Windows expands the variable at each start, so that the Windows folder is found whatever the system drive.</summary>
        public const string RootPath = CounterSetNames.RootDefinition;
        /// <summary>The folder of a run is the machine name, then the date and the number of the run.</summary>
        public const string SubdirectoryPattern = "yyyyMMdd\\-NNNNNN";

        const string ThrottlingObject = "MSExchangeTransport ResourceThrottling";

        /// <summary>
        /// The only elements the definition is made of. None of them names a program, a script or a task to run; the generator refuses to return a definition with any other element (an
        /// element is added here, on purpose, or it is not written).
        /// </summary>
        static readonly string[] AllowedElements =
        {
            "DataCollectorSet", "Duration", "Description", "SchedulesEnabled", "RootPath", "Segment", "SegmentMaxDuration", "SegmentMaxSize", "SubdirectoryFormat", "SubdirectoryFormatPattern",
            "TaskRunAsSelf", "UserAccount", "StopOnCompletion", "PerformanceCounterDataCollector", "DataCollectorType", "Name", "FileName", "FileNameFormat", "LogAppend", "LogCircular",
            "LogOverwrite", "SampleInterval", "SegmentMaxRecords", "LogFileFormat", "Counter", "CounterDisplayName", "Schedule", "StartDate", "StartTime", "Days", "DataManager", "Enabled",
            "CheckBeforeRunning", "MinFreeDisk", "MaxSize", "MaxFolderCount", "ResourcePolicy", "ReportFileName", "RuleTargetFileName"
        };

        /// <summary>The elements of a collector set that name a program, a script, a task or another set to start, or that bring a collector other than a performance counter: never written, whatever else changes.</summary>
        static readonly string[] ForbiddenElements =
        {
            "Task", "TaskArguments", "TaskUserTextArguments", "TaskName", "Executable", "Command", "CommandLine", "Script", "Program", "Action", "TriggerDataCollectorSet",
            "AlertDataCollector", "TraceDataCollector", "ApiTracingDataCollector", "ConfigurationDataCollector", "Alert", "Trigger", "Password", "RunAs", "Server", "Security"
        };

        /// <summary>The names of the elements of the definition, each once, in the order they first appear.</summary>
        internal static string[] ElementNames(string xml)
        {
            var names = new List<string>();
            int at = 0;
            while ((at = xml.IndexOf('<', at)) >= 0)
            {
                int start = at + 1;
                if (start < xml.Length && xml[start] == '/') { at = start; continue; }
                int end = start;
                while (end < xml.Length && (char.IsLetterOrDigit(xml[end]) || xml[end] == '_')) end++;
                if (end > start) { string name = xml.Substring(start, end - start); if (!names.Contains(name)) names.Add(name); }
                at = end;
            }
            return names.ToArray();
        }

        /// <summary>The elements the generator may write, and the ones it never writes, for the tests.</summary>
        internal static string[] AllowedElementNames() { return (string[])AllowedElements.Clone(); }
        internal static string[] ForbiddenElementNames() { return (string[])ForbiddenElements.Clone(); }

        /// <summary>Refuses a definition that holds an element that names a program, a script or a task, or any element that is not in the closed list.</summary>
        internal static void AssertNoProgram(string xml)
        {
            foreach (string name in ElementNames(xml))
            {
                if (Array.IndexOf(ForbiddenElements, name) >= 0) throw new InvalidOperationException("The definition holds the element " + name + ", which names a program, a script or a task.");
                if (Array.IndexOf(AllowedElements, name) < 0) throw new InvalidOperationException("The definition holds the element " + name + ", which is not in the list of the elements the definition is made of.");
            }
        }

        /// <summary>The processes whose back pressure is counted. Each is a path of its own: the instance of this object is the name of the process.</summary>
        static readonly string[] ThrottlingInstances = { "edgetransport", "msexchangefrontendtransport", "msexchangedelivery", "msexchangesubmission" };

        /// <summary>The instance of the paths of the counters that stand for the whole server (the kind Total), as Windows names it for each object.</summary>
        static readonly Dictionary<string, string> TotalInstances = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            { "MSExchangeTransport Queues", "_total" },
            { "Processor", "_Total" },
            { "ASP.NET Applications", "*" }
        };

        /// <summary>Mailbox or Edge, whatever the case; any other text is refused.</summary>
        public static string NormalRole(string role)
        {
            if (string.Equals(role, "Mailbox", StringComparison.OrdinalIgnoreCase)) return "Mailbox";
            if (string.Equals(role, "Edge", StringComparison.OrdinalIgnoreCase)) return "Edge";
            throw new ArgumentException("The role is Mailbox or Edge.", "role");
        }

        /// <summary>The paths of the counters of a role, in the order of the list: an object, an instance when its kind has one, a counter.</summary>
        public static string[] Paths(string role)
        {
            string normal = NormalRole(role);
            var paths = new List<string>();
            foreach (CounterDef counter in CounterCatalogue.ForRole(normal))
            {
                foreach (string instance in InstancesOf(counter))
                    paths.Add("\\" + counter.Object + instance + "\\" + counter.Name);
            }
            return paths.ToArray();
        }

        static IEnumerable<string> InstancesOf(CounterDef counter)
        {
            switch (counter.Kind)
            {
                case InstanceKind.None:
                    yield return "";
                    break;
                case InstanceKind.Total:
                    string total;
                    if (!TotalInstances.TryGetValue(counter.Object, out total))
                        throw new InvalidOperationException("The instance of the total of " + counter.Object + " is not known.");
                    yield return "(" + total + ")";
                    break;
                default:
                    if (string.Equals(counter.Object, ThrottlingObject, StringComparison.OrdinalIgnoreCase))
                    {
                        foreach (string process in ThrottlingInstances) yield return "(" + process + ")";
                    }
                    else yield return "(*)";
                    break;
            }
        }

        /// <summary>The instances that are written next to the throttling counter, for the tests that check them against the rule of the list.</summary>
        internal static string[] ThrottlingProcessNames() { return (string[])ThrottlingInstances.Clone(); }

        static string Escape(string text)
        {
            return text.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;");
        }

        static void Element(StringBuilder xml, int depth, string name, string value)
        {
            xml.Append(' ', depth * 2).Append('<').Append(name).Append('>').Append(Escape(value)).Append("</").Append(name).Append(">\n");
        }

        /// <summary>
        /// The XML of the complete definition of the set of a role, in the shape that a working set exports and "logman import" reads: no field that describes one machine
        /// or one moment, the hours written HH:mm:ss, one element per line. A counter is written twice, as a path and as a display name.
        /// </summary>
        public static string Xml(string role)
        {
            string[] paths = Paths(role);
            var xml = new StringBuilder(16 * 1024);
            xml.Append("<DataCollectorSet>\n");
            Element(xml, 1, "Duration", RunSeconds.ToString(CultureInfo.InvariantCulture));
            Element(xml, 1, "Description", Description);
            Element(xml, 1, "SchedulesEnabled", "-1");
            Element(xml, 1, "RootPath", RootPath);
            Element(xml, 1, "Segment", "0");
            Element(xml, 1, "SegmentMaxDuration", "0");
            Element(xml, 1, "SegmentMaxSize", RunSizeLimitMB.ToString(CultureInfo.InvariantCulture));
            Element(xml, 1, "SubdirectoryFormat", "3");
            Element(xml, 1, "SubdirectoryFormatPattern", SubdirectoryPattern);
            Element(xml, 1, "TaskRunAsSelf", "0");
            Element(xml, 1, "UserAccount", "SYSTEM");
            Element(xml, 1, "StopOnCompletion", "0");
            xml.Append("  <PerformanceCounterDataCollector>\n");
            Element(xml, 2, "DataCollectorType", "0");
            Element(xml, 2, "Name", CounterFileBase);
            Element(xml, 2, "FileName", CounterFileBase);
            Element(xml, 2, "FileNameFormat", "0");
            Element(xml, 2, "LogAppend", "0");
            Element(xml, 2, "LogCircular", "0");
            Element(xml, 2, "LogOverwrite", "0");
            Element(xml, 2, "SampleInterval", SampleSeconds.ToString(CultureInfo.InvariantCulture));
            Element(xml, 2, "SegmentMaxRecords", "0");
            Element(xml, 2, "LogFileFormat", "0");
            foreach (string path in paths) Element(xml, 2, "Counter", path);
            foreach (string path in paths) Element(xml, 2, "CounterDisplayName", path);
            xml.Append("  </PerformanceCounterDataCollector>\n");
            for (int hour = 0; hour < Schedules; hour++)
            {
                xml.Append("  <Schedule>\n");
                Element(xml, 2, "StartDate", StartDate);
                Element(xml, 2, "StartTime", hour.ToString("00", CultureInfo.InvariantCulture) + ":00:00");
                Element(xml, 2, "Days", "127");
                xml.Append("  </Schedule>\n");
            }
            xml.Append("  <DataManager>\n");
            Element(xml, 2, "Enabled", "-1");
            Element(xml, 2, "CheckBeforeRunning", "0");
            Element(xml, 2, "MinFreeDisk", "0");
            Element(xml, 2, "MaxSize", MaxSizeMB.ToString(CultureInfo.InvariantCulture));
            Element(xml, 2, "MaxFolderCount", MaxFolders.ToString(CultureInfo.InvariantCulture));
            Element(xml, 2, "ResourcePolicy", "1");
            Element(xml, 2, "ReportFileName", "report.html");
            Element(xml, 2, "RuleTargetFileName", "report.xml");
            xml.Append("  </DataManager>\n");
            xml.Append("</DataCollectorSet>\n");
            AssertNoProgram(xml.ToString());
            return xml.ToString();
        }

        /// <summary>The name of the file of the collector without its extension.</summary>
        public static readonly string CounterFileBase = System.IO.Path.GetFileNameWithoutExtension(CounterSetNames.FileName);
    }

    /// <summary>The blocks of one role, as the text of a Windows PowerShell 5.1 script. Built from constants only.</summary>
    public sealed class CounterSetBlocks
    {
        /// <summary>Mailbox or Edge.</summary>
        public string Role { get; private set; }
        /// <summary>The XML of the definition, as it is inside the Create block.</summary>
        public string Xml { get; private set; }
        /// <summary>The number of counter paths of the definition.</summary>
        public int PathCount { get; private set; }
        /// <summary>Creates the set from the XML, written in a folder that only administrators can change and removed after the import, and compares what Windows registered with it; never changes a set that exists; does not start it.</summary>
        public string Create { get; private set; }
        /// <summary>Says whether the set exists, the state of its task, and what the folder of the runs holds.</summary>
        public string Check { get; private set; }
        /// <summary>First step of the removal: stops and deletes the set. Its folders stay.</summary>
        public string RemoveSet { get; private set; }
        /// <summary>Second step of the removal, to run on purpose: removes the folder of the runs, only when the set is gone and the folder holds nothing but its run folders.</summary>
        public string RemoveFolders { get; private set; }

        /// <summary>The path of the programs and of the folders that every block uses, relative to the Windows folder.</summary>
        public const string LogmanRelative = "System32\\logman.exe", CmdRelative = "System32\\cmd.exe";
        /// <summary>The folder of the tasks of the collector sets in the task scheduler; Windows owns the task of the set.</summary>
        public const string TaskFolder = "\\Microsoft\\Windows\\PLA\\";
        /// <summary>The name of a run folder as the blocks recognise it (the machine name, the date, the number of the run).</summary>
        public const string RunFolderPattern = "^[A-Za-z0-9._-]+_[0-9]{8}-[0-9]{6}$";
        /// <summary>
        /// The folder of the Windows folder under which the Create block makes the folder that holds the definition for the import. Its default permissions give write access to SYSTEM, the
        /// administrators and TrustedInstaller only (the other accounts read), and so do the ones of System32\LogFiles; the Temp folder of Windows and the temporary folder of the user do not.
        /// The block checks the permissions of the folder it made, by identifier, before it writes in it.
        /// </summary>
        public const string DefinitionParent = "Logs";
        /// <summary>The identifiers (short form and complete form) of the accounts that may own and change the folder of the definition: SYSTEM, the local administrators, TrustedInstaller.</summary>
        public const string TrustedIdentifiers = "SY|BA|S-1-5-18|S-1-5-32-544|S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464";
        /// <summary>The elements that Create refuses to find, with content, in the definition that Windows registered: the ones that name a program, a script, a task or another set.</summary>
        public const string ProgramElements = "Task|TaskArguments|TaskUserTextArguments|TaskName|Executable|Command|CommandLine|Script|Program|Action|TriggerDataCollectorSet";

        const string HeaderLines =
            "$name = '@@NAME@@'\n" +
            "$root = Join-Path $env:SystemRoot '@@ROOT@@'\n" +
            "$logman = Join-Path $env:SystemRoot '@@LOGMAN@@'\n";

        // What the root of the runs holds: $other counts the entries that are not run folders of the set, and every link. The data manager of Windows deletes any folder of
        // the root and follows a junction or a link out of it: a root that holds anything else, or a link, is never used.
        const string RootCheck =
            "$other = 0\n" +
            "if (Test-Path -LiteralPath $root) {\n" +
            "    $item = Get-Item -LiteralPath $root -Force\n" +
            "    if (-not $item.PSIsContainer -or ([string]$item.Attributes) -like '*ReparsePoint*') {\n" +
            "        $other = 1\n" +
            "    } else {\n" +
            "        foreach ($entry in @(Get-ChildItem -LiteralPath $root -Force)) {\n" +
            "            if (-not $entry.PSIsContainer -or ([string]$entry.Attributes) -like '*ReparsePoint*' -or $entry.Name -notmatch '@@PATTERN@@') { $other++ }\n" +
            "        }\n" +
            "    }\n" +
            "}\n";

        const string CreateBody =
            "$xml = @'\n" +
            "@@XML@@" +
            "'@\n" +
            RootCheck +
            "$written = ($xml -split '<Counter>').Count - 1\n" +
            "$problem = ''\n" +
            "$made = ''\n" +
            "$parent = Join-Path $env:SystemRoot '@@PARENT@@'\n" +
            "$folder = Join-Path $parent ($name + '-' + (Get-Random))\n" +
            "$file = Join-Path $folder 'definition.xml'\n" +
            "$copy = Join-Path $folder 'registered.xml'\n" +
            "if ($other) {\n" +
            "    'Refused: the folder of the runs is a link or holds something that is not a run folder of the set. Nothing was changed. Nothing else may ever be put there.'\n" +
            "} else {\n" +
            "    $item = Get-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue\n" +
            "    if (-not $item -or -not $item.PSIsContainer -or ([string]$item.Attributes) -like '*ReparsePoint*') { $problem = 'the Windows folder @@PARENT@@ is missing or is a link' }\n" +
            "    if (-not $problem) {\n" +
            "        try { New-Item -ItemType Directory -Path $folder -ErrorAction Stop | Out-Null; $made = 'yes' } catch { $problem = 'the folder for the definition cannot be created' }\n" +
            "    }\n" +
            "    if (-not $problem) {\n" +
            "        $item = Get-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue\n" +
            "        if (-not $item -or -not $item.PSIsContainer -or ([string]$item.Attributes) -like '*ReparsePoint*') { $problem = 'the folder for the definition is a link' }\n" +
            "    }\n" +
            "    if (-not $problem) {\n" +
            "        $sddl = (Get-Acl -LiteralPath $folder).Sddl\n" +
            "        $rest = $sddl -replace '\\(A;[A-Z]*;[^;]*;;;(@@TRUSTED@@)\\)', ''\n" +
            "        $rest = $rest -replace '\\(A;[A-Z]*;(GR|GX|RC|RP|LC|FR|FX|0x1200a9|0x120089|0x1200a0|0x120080)+;;;[^)]+\\)', ''\n" +
            "        $rest = $rest -replace '\\(A;[A-Z]*IO[A-Z]*;[^;]*;;;CO\\)', ''\n" +
            "        if ($sddl -notmatch '^O:(@@TRUSTED@@)(G:|D:)' -or $sddl -notmatch '\\(A;[A-Z]*;FA;;;SY\\)' -or $rest -match '\\((A|OA|XA);') { $problem = 'the folder for the definition could be changed by an account that is not an administrator' }\n" +
            "    }\n" +
            "    if (-not $problem) {\n" +
            "        try { $xml | Out-File -LiteralPath $file -Encoding Unicode -NoClobber -ErrorAction Stop } catch { $problem = 'the definition cannot be written there' }\n" +
            "    }\n" +
            "    if (-not $problem) {\n" +
            "        $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue\n" +
            "        if (-not $item -or $item.PSIsContainer -or ([string]$item.Attributes) -like '*ReparsePoint*') { $problem = 'the definition file is a link' }\n" +
            "    }\n" +
            "    if ($problem) {\n" +
            "        'Refused: ' + $problem + '. Nothing was changed.'\n" +
            "    } else {\n" +
            "        & $logman import -n $name -xml $file | Out-Null\n" +
            "        $code = $LASTEXITCODE\n" +
            "        if ($code -eq 0) { 'Created. Windows starts the first run at the next full hour of this server: nothing is collected before it.' } elseif ($code -eq 0x803000B7) { 'Exists, left unchanged' } else { 'Error 0x{0:X8}' -f $code }\n" +
            "        if ($code -eq 0 -or $code -eq 0x803000B7) {\n" +
            "            & $logman export -n $name -xml $copy | Out-Null\n" +
            "            $read = $LASTEXITCODE\n" +
            "            $item = Get-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue\n" +
            "            if ($read -ne 0 -or -not $item -or $item.PSIsContainer -or ([string]$item.Attributes) -like '*ReparsePoint*') {\n" +
            "                'Registered: could not be read back.'\n" +
            "            } else {\n" +
            "                $registered = (Get-Content -LiteralPath $copy -Raw) -replace '\\x00', ''\n" +
            "                $given = ''\n" +
            "                if ($registered -match '<RootPath>([^<]*)</RootPath>') { $given = $Matches[1] }\n" +
            "                $differences = ''\n" +
            "                if ($registered -notmatch ('<Name>' + $name + '</Name>')) { $differences += ' name,' }\n" +
            "                if ($given -ne '@@ROOTDEF@@' -and $given -ne $root) { $differences += ' folder of the runs,' }\n" +
            "                if ((($registered -split '<Counter>').Count - 1) -ne $written) { $differences += ' number of counters,' }\n" +
            "                if ((($registered -split '<PerformanceCounterDataCollector>').Count - 1) -ne 1 -or $registered -match '<(AlertDataCollector|TraceDataCollector|ApiTracingDataCollector|ConfigurationDataCollector)>') { $differences += ' kind of data collector,' }\n" +
            "                if ($registered -match '<(@@PROGRAMS@@)>[^<\\s]') { $differences += ' task or program,' }\n" +
            "                if ($differences) { 'Registered: differs from what was written:' + ($differences -replace ',$', '') + '. Do not start it: remove it with Remove, step 1.' } else { 'Registered: the name, the folder of the runs and the {0} counters are the ones that were written; no task, no program.' -f $written }\n" +
            "            }\n" +
            "        }\n" +
            "    }\n" +
            "    if ($made) {\n" +
            "        Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue\n" +
            "        Remove-Item -LiteralPath $copy -ErrorAction SilentlyContinue\n" +
            "        Remove-Item -LiteralPath $folder -ErrorAction SilentlyContinue\n" +
            "        if (Test-Path -LiteralPath $folder) { 'The temporary folder could not be removed: ' + $folder }\n" +
            "    }\n" +
            "}\n";

        const string CheckBody =
            "& $logman query $name | Out-Null\n" +
            "$code = $LASTEXITCODE\n" +
            "if ($code -eq 0) { 'Set: exists' } elseif ($code -eq 0x80300002) { 'Set: missing' } else { 'Set: error 0x{0:X8}' -f $code }\n" +
            "if ($code -eq 0) {\n" +
            "    try {\n" +
            "        $task = Get-ScheduledTask -TaskPath '@@TASKFOLDER@@' -TaskName $name -ErrorAction Stop\n" +
            "        $info = Get-ScheduledTaskInfo -TaskPath '@@TASKFOLDER@@' -TaskName $name -ErrorAction Stop\n" +
            "        'Task: state {0}, {1} triggers, last result 0x{2:X}, next start {3}' -f $task.State, @($task.Triggers).Count, $info.LastTaskResult, (([string]$info.NextRunTime) -replace '^(\\d\\d)/(\\d\\d)/(\\d{4}) ', '$3-$1-$2 ')\n" +
            "    } catch { 'Task: not read' }\n" +
            "}\n" +
            RootCheck +
            "if (-not (Test-Path -LiteralPath $root)) {\n" +
            "    'Folder: not created yet (Windows creates it at the first start)'\n" +
            "} elseif ($other) {\n" +
            "    'Folder: refused, {0} entries are links or are not run folders of the set. Nothing else may be put there: Windows deletes any folder of it and follows links.' -f $other\n" +
            "} else {\n" +
            "    $folders = @(Get-ChildItem -LiteralPath $root -Directory | Sort-Object CreationTime)\n" +
            "    $bytes = 0\n" +
            "    foreach ($folder in $folders) { foreach ($file in @(Get-ChildItem -LiteralPath $folder.FullName -File)) { $bytes += $file.Length } }\n" +
            "    $tenths = (($bytes * 10) + 524288) -shr 20\n" +
            "    'Folder: {0} run folders, {1}.{2} MB' -f $folders.Count, (($tenths - ($tenths % 10)) / 10), ($tenths % 10)\n" +
            "    if ($folders.Count) {\n" +
            "        $csv = Get-ChildItem -LiteralPath $folders[-1].FullName -Filter '@@FILE@@'\n" +
            "        if ($csv) { 'Newest run: {0}, {1} bytes, last written {2}' -f $folders[-1].Name, $csv.Length, (([string]$csv.LastWriteTime) -replace '^(\\d\\d)/(\\d\\d)/(\\d{4}) ', '$3-$1-$2 ') }\n" +
            "    }\n" +
            "    'Permissions: ' + (Get-Acl -LiteralPath $root).Sddl\n" +
            "}\n";

        const string RemoveSetBody =
            "& $logman stop $name | Out-Null\n" +
            "& $logman delete $name | Out-Null\n" +
            "$code = $LASTEXITCODE\n" +
            "if ($code -eq 0) { 'Set: removed. The folders of its runs are still there: the second step removes them.' } elseif ($code -eq 0x80300002) { 'Set: was not there' } else { 'Set: error 0x{0:X8}' -f $code }\n";

        const string RemoveFoldersBody =
            "& $logman query $name | Out-Null\n" +
            "$code = $LASTEXITCODE\n" +
            RootCheck +
            "if ($code -ne 0x80300002) {\n" +
            "    'Folders: not removed. The set still exists or could not be read: run the first step before this one.'\n" +
            "} elseif (-not (Test-Path -LiteralPath $root)) {\n" +
            "    'Folders: there are none'\n" +
            "} elseif ($other) {\n" +
            "    'Folders: not removed. The folder is a link or holds something that is not a run folder of the set: nothing was touched.'\n" +
            "} else {\n" +
            "    & (Join-Path $env:SystemRoot '@@CMD@@') /c rd /s /q $root\n" +
            "    if (Test-Path -LiteralPath $root) { 'Folders: still there' } else { 'Folders: removed' }\n" +
            "}\n";

        static string Fill(string template, string xml)
        {
            string text = template
                .Replace("@@NAME@@", CounterSetNames.SetName)
                .Replace("@@ROOT@@", CounterSetNames.RootRelative)
                .Replace("@@LOGMAN@@", LogmanRelative)
                .Replace("@@CMD@@", CmdRelative)
                .Replace("@@TASKFOLDER@@", TaskFolder)
                .Replace("@@FILE@@", CounterSetNames.FileName)
                .Replace("@@PARENT@@", DefinitionParent)
                .Replace("@@TRUSTED@@", TrustedIdentifiers)
                .Replace("@@PROGRAMS@@", ProgramElements)
                .Replace("@@ROOTDEF@@", CounterSetNames.RootDefinition)
                .Replace("@@PATTERN@@", RunFolderPattern);
            return xml == null ? text : text.Replace("@@XML@@", xml);
        }

        /// <summary>The blocks of a role (Mailbox or Edge, whatever the case). The same text every time: nothing but the role selects it.</summary>
        public static CounterSetBlocks Build(string role)
        {
            string normal = CounterSetDefinition.NormalRole(role);
            string xml = CounterSetDefinition.Xml(normal);
            return new CounterSetBlocks
            {
                Role = normal,
                Xml = xml,
                PathCount = CounterSetDefinition.Paths(normal).Length,
                Create = Fill(HeaderLines + CreateBody, xml),
                Check = Fill(HeaderLines + CheckBody, null),
                RemoveSet = Fill(HeaderLines + RemoveSetBody, null),
                RemoveFolders = Fill(HeaderLines + RemoveFoldersBody, null)
            };
        }
    }
}
