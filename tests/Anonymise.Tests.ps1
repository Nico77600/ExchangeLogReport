#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The anonymised export (Engine.Anonymise.cs): what each class of column becomes, the key, the failures that stop the export, and, on the
# demonstration database, that no value of a personal class is left in any file (page, data files, CSV files, description, e-mail summary).

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:ClearMeta = $null
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-anon-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Apply = [ExchangeLogReport.ReportBuilder].GetMethod('ApplyAnonymisation', [Reflection.BindingFlags]'NonPublic,Static')
    $script:ContextType = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder+ReportContext', $true)
    $script:Counter = 0

    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') | ConvertFrom-Json
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Database = $demo.Database
    $script:Servers = @($script:Settings.Servers.Name)

    function New-Folder([string]$Name) {
        $script:Counter++
        $path = Join-Path $script:Work ('{0}{1}' -f $Name, $script:Counter)
        [void][IO.Directory]::CreateDirectory($path)
        $path
    }

    # ---------------------------------------------------------------- units: one dataset through the hook

    function New-UnitStore([string]$Domains = 'contoso.com;partner-owned.example') {
        $store = [ExchangeLogReport.Store]::new((Join-Path (New-Folder 'store') 'unit.sqlite'), $false, 'synthetic')
        $store.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('mailflow_accepted_domains','$Domains');")
        $store
    }
    function Invoke-Hook($Context) {
        try { $script:Apply.Invoke($null, @($Context)) | Out-Null }
        catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    # Runs the hook on a context holding one dataset; -Columns are 'Name:kind' (the class comes from the vocabulary, or 'Name:kind:class').
    function Invoke-Unit {
        param([string]$Dataset = 'users', [string[]]$Columns, [object[]]$Rows, [hashtable]$Options = @{}, [string[]]$Servers = @('EX1', 'EX2'), [string]$Domains = 'contoso.com;partner-owned.example',
            [hashtable]$Ext = $null, [string[]]$Users = @(), [switch]$KeepContext)
        $store = New-UnitStore $Domains
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.Anonymise = $true; $q.ConfiguredServers = [string[]]$Servers; $q.OutputFolder = New-Folder 'out'; $q.FilePrefix = 'u'; $q.Users = [string[]]$Users
            foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
            $set = [ExchangeLogReport.Dataset]::new($Dataset, $Dataset)
            foreach ($c in $Columns) {
                $p = $c.Split(':')
                $column = $set.Add($p[0], $p[1])
                if ($p.Count -gt 2) { $column.Class = $p[2] }
            }
            foreach ($r in $Rows) {
                # The cells are the .NET values (a value that came through a pipeline can carry a PowerShell wrapper).
                $cells = [object[]]::new(@($r).Count)
                for ($i = 0; $i -lt $cells.Length; $i++) { $v = $r[$i]; if ($v -is [psobject]) { $v = $v.PSObject.BaseObject }; $cells[$i] = $v }
                $set.Rows.Add($cells)
            }
            $x = [Activator]::CreateInstance($script:ContextType)
            $x.Store = $store; $x.Request = $q; $x.Result = [ExchangeLogReport.ReportResult]::new()
            $x.Sets = [Collections.Generic.List[ExchangeLogReport.Dataset]]::new(); $x.Sets.Add($set)
            $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
            # The description of a module as the JSON node that the modules of the engine hand over.
            if ($Ext) { foreach ($k in $Ext.Keys) { $x.Ext[$k] = [Text.Json.Nodes.JsonNode]::Parse(($Ext[$k] | ConvertTo-Json -Depth 20 -Compress)) } }
            Invoke-Hook $x
            [pscustomobject]@{ Rows = @($set.Rows | ForEach-Object { , $_ }); Set = $set; Request = $q; Result = $x.Result; Ext = $x.Ext; Context = $x }
        } finally { $store.Dispose() }
    }
    function Get-Cell($Run, [int]$Row = 0, [int]$Column = 0) { $Run.Rows[$Row][$Column] }
    # The description that the engine wrote for the export (a JSON node in the result) as a hashtable.
    function Get-Anonymised($Run) { $Run.Result.Ext['anonymised'].ToJsonString() | ConvertFrom-Json -AsHashtable -Depth 10 }

    # ---------------------------------------------------------------- reports of the demonstration database

    # A report of the demonstration database through the engine (the host options that the engine has a field for are given as fields).
    function Invoke-Report {
        param([bool]$Anonymise = $true, [bool]$Detailed = $true, [bool]$Edge = $false, [hashtable]$Options = @{}, [string[]]$Users = @(), [string]$Health = $null, [string]$Culture = 'en-US',
            [string]$Name = 'r', [int]$Budget = 64)
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Culture)
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.EndMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 86400000; $q.StartMs = $q.EndMs - 5 * 86400000
            $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $true; $q.MemoryBudgetMB = $Budget; $q.Parallelism = 1; $q.HtmlLayout = 'Auto'
            $names = $script:Servers
            $q.ConfiguredServers = [string[]]$names; $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
            $q.Edge = $Edge; if ($Edge) { $q.EdgeServers = [string[]]$names[0..0]; $q.ConfiguredServers = [string[]]$names[0..0]; $q.Servers = [string[]]$names[0..0] }
            $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
            $q.OutputFolder = New-Folder $Name
            $q.Users = [string[]]$Users
            $q.Health = $Health
            $q.Anonymise = $Anonymise
            foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
            $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
            try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
            [pscustomobject]@{ Result = $result; Folder = $q.OutputFolder; Request = $q }
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    }

    function Expand-Pack([string]$Text) {
        $ms = [IO.MemoryStream]::new([Convert]::FromBase64String($Text), $false)
        $gz = [IO.Compression.GZipStream]::new($ms, [IO.Compression.CompressionMode]::Decompress)
        $reader = [IO.StreamReader]::new($gz)
        try { $reader.ReadToEnd() } finally { $reader.Dispose(); $gz.Dispose(); $ms.Dispose() }
    }
    # The description of a report page as a hashtable (case sensitive keys: the mail statistics hold keys that differ by case) and its text.
    function Read-Meta([string]$Folder) {
        $html = [IO.File]::ReadAllText((Join-Path $Folder 'ExchangeLogs.html'))
        $text = [regex]::Match($html, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        [pscustomobject]@{ Text = $text; Meta = ($text | ConvertFrom-Json -AsHashtable -Depth 50) }
    }
    # Every data file of the page as parsed datasets (rows per dataset, the detail columns put back).
    function Read-Datasets([string]$Folder) {
        $meta = (Read-Meta $Folder).Meta
        $html = [IO.File]::ReadAllText((Join-Path $Folder 'ExchangeLogs.html'))
        $files = [Collections.Generic.List[string]]::new()
        if ($meta['data']['folder']) { foreach ($f in @($meta['data']['files'])) { $files.Add([IO.File]::ReadAllText((Join-Path (Join-Path $Folder $meta['data']['folder']) $f['name']))) } }
        else { foreach ($m in [regex]::Matches($html, '<script(?: nonce="[^"]*")?>(__exl\.file\("[^"]+","[^"]+"\);\n[^<]*)</script>')) { $files.Add($m.Groups[1].Value) } }
        $pushes = foreach ($text in $files) { [regex]::Matches($text, '__exl\.push\("([cd])","([^"]+)",(\d+),(\d+),"([^"]+)"\);') }
        $sets = @{}
        foreach ($m in @($pushes | Where-Object { $_.Groups[1].Value -eq 'c' })) {
            $chunk = Expand-Pack $m.Groups[5].Value | ConvertFrom-Json -Depth 50
            if (-not $sets.ContainsKey($chunk.set)) { $sets[$chunk.set] = [Collections.Generic.List[object]]::new() }
            foreach ($row in $chunk.rows) { $sets[$chunk.set].Add($row) }
        }
        foreach ($m in @($pushes | Where-Object { $_.Groups[1].Value -eq 'd' })) {
            $block = Expand-Pack $m.Groups[5].Value | ConvertFrom-Json -Depth 50
            $columns = @($meta['datasets'][$m.Groups[2].Value]['detailColumns'])
            $first = [int]$m.Groups[3].Value
            for ($j = 0; $j -lt @($block.rows).Count; $j++) { for ($x = 0; $x -lt $columns.Count; $x++) { $sets[$m.Groups[2].Value][$first + $j][$columns[$x]] = @($block.rows)[$j][$x] } }
        }
        [pscustomobject]@{ Sets = $sets; Meta = $meta }
    }
    # All the text of a report folder that a reader can reach: the files as written, every data pack unpacked, the description without the static help and reasons.
    function Get-OutputText([string]$Folder) {
        $sb = [Text.StringBuilder]::new()
        foreach ($f in Get-ChildItem -LiteralPath $Folder -Recurse -File -Force) {
            if ($f.Name -eq 'ExchangeLogs.html') {
                $meta = Read-Meta $Folder
                $copy = $meta.Meta; [void]$copy.Remove('help'); [void]$copy.Remove('reasons')
                [void]$sb.AppendLine(($copy | ConvertTo-Json -Depth 50 -Compress))
                $text = [IO.File]::ReadAllText($f.FullName)
            }
            else { $text = [IO.File]::ReadAllText($f.FullName); [void]$sb.AppendLine($text) }
            foreach ($m in [regex]::Matches($text, '__exl\.push\("[cd]","[^"]+",\d+,\d+,"([^"]+)"\);')) { [void]$sb.AppendLine((Expand-Pack $m.Groups[1].Value)) }
        }
        $sb.ToString()
    }
    # The class of a column as the page says it (a column can be classed by the code that adds it), else the one of the vocabulary.
    function Get-ColumnClass([string]$Dataset, [string]$Column) {
        if (-not $script:ClearMeta) { $script:ClearMeta = (Read-Meta $script:Clear.Folder).Meta }
        $set = $script:ClearMeta['datasets'][$Dataset]
        if ($set) { $c = @($set['columns'] | Where-Object { $_['name'] -eq $Column }); if ($c.Count) { return $c[0]['class'] } }
        [ExchangeLogReport.ColumnClasses]::Of($Dataset, $Column)
    }
    function Get-Csv([string]$Folder, [string]$Name) { Import-Csv -LiteralPath (Join-Path $Folder "ExchangeLogs-$Name.csv") -Delimiter ';' }
    $script:CsvDatasets = [ordered]@{
        'Servers' = 'servers'; 'Daily' = 'daily'; 'Users' = 'users'; 'Clients' = 'clients'; 'Operations' = 'operations'; 'Authentication' = 'authentication'
        'SmtpClients' = 'smtpclients'; 'ClientSessions' = 'sessions'; 'ClientAccess-Requests' = 'issues'; 'Messages' = 'messages'; 'SmtpSessions' = 'smtp'
        'MailStatistics-Connectors' = 'mailstatsconnectors'; 'MailStatistics-Domains' = 'mailstatsdomains'; 'MailStatistics-Hourly' = 'mailstatshourly'
    }

    # The personal values of a clear report: every value of a column of class account, address, device, ip, subject or host (except the collected servers), the user agents,
    # message identifiers and request identifiers, and the parts that identify them (the local part of an address, the account name without its domain, the domain that is not ours).
    function Get-PersonalValues($Clear, [string[]]$OwnDomains = @('contoso.com'), [switch]$KeepDomains) {
        $values = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ips = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $isServer = { param($v) $first = ($v -split '\.')[0]; $script:Servers -contains $first }
        $add = {
            param([string]$Class, [string]$Cell)
            if (-not $Cell) { return }
            foreach ($piece in ($Cell -split '\s*[,;]\s*')) {
                $v = ($piece -replace '\s+x\d+$', '').Trim()
                if ($v.Length -lt 5 -or $v -in 'Not available', 'Not applicable', 'Anonymous') { continue }
                switch ($Class) {
                    'ip' { [void]$ips.Add($v) }
                    'host' { if (-not (& $isServer $v) -and $v -notmatch '\\') { [void]$values.Add($v) } }
                    'address' {
                        [void]$values.Add($v)
                        $at = $v.LastIndexOf('@')
                        if ($at -gt 3) { [void]$values.Add($v.Substring(0, $at)) }
                        if ($at -gt 0 -and -not $KeepDomains) { $d = $v.Substring($at + 1); if ($OwnDomains -notcontains $d) { [void]$values.Add($d) } }
                    }
                    'account' {
                        [void]$values.Add($v)
                        if ($v.Contains('\')) { $s = $v.Substring($v.IndexOf('\') + 1); if ($s.Length -ge 5) { [void]$values.Add($s) } }
                        elseif ($v.Contains('@')) { [void]$values.Add($v.Substring(0, $v.LastIndexOf('@'))) }
                    }
                    default { [void]$values.Add($v) }
                }
            }
        }
        $data = Read-Datasets $Clear.Folder
        foreach ($name in $data.Meta['datasets'].Keys) {
            $columns = @($data.Meta['datasets'][$name]['columns'])
            for ($i = 0; $i -lt $columns.Count; $i++) {
                $class = $columns[$i]['class']
                $text = $columns[$i]['name'] -in 'User agent', 'Last user agent', 'Message ID', 'Request ID'
                if ($class -notin 'account', 'address', 'device', 'ip', 'subject', 'host' -and -not $text) { continue }
                foreach ($row in $data.Sets[$name]) {
                    $cell = $row[$i]
                    foreach ($one in @($cell)) { & $add $(if ($text) { 'text' } else { $class }) ([string]$one) }
                }
            }
        }
        foreach ($file in $script:CsvDatasets.Keys) {
            $path = Join-Path $Clear.Folder "ExchangeLogs-$file.csv"
            if (-not (Test-Path -LiteralPath $path)) { continue }
            foreach ($row in (Import-Csv -LiteralPath $path -Delimiter ';')) {
                foreach ($p in $row.PSObject.Properties) {
                    $class = [ExchangeLogReport.ColumnClasses]::Of($script:CsvDatasets[$file], $p.Name)
                    $text = $p.Name -in 'User agent', 'Last user agent', 'Message ID', 'Request ID'
                    if ($class -in 'account', 'address', 'device', 'ip', 'subject', 'host' -or $text) { & $add $(if ($text) { 'text' } else { $class }) ([string]$p.Value) }
                }
            }
        }
        [pscustomobject]@{ Values = @($values | ForEach-Object { $_ -replace '^<|>$', '' }); Ips = @($ips) }
    }
    # The values of the list that appear in the text: as written, as JSON text (backslashes doubled), the IP addresses as whole addresses.
    function Find-Values([string]$Text, $Personal) {
        $found = [Collections.Generic.List[string]]::new()
        foreach ($v in $Personal.Values) {
            if ($Text.IndexOf($v, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or ($v.Contains('\') -and $Text.IndexOf($v.Replace('\', '\\'), [StringComparison]::OrdinalIgnoreCase) -ge 0)) { $found.Add($v) }
        }
        foreach ($ip in $Personal.Ips) {
            if ($Text -match ('(?<![\d.:])' + [regex]::Escape($ip) + '(?![\d.]*\d)(?!/)')) { $found.Add($ip) }
        }
        , $found.ToArray()
    }

    $script:Clear = Invoke-Report -Anonymise $false -Name 'clear'
    $script:Anon = Invoke-Report -Name 'anon'
    $script:Personal = Get-PersonalValues $script:Clear
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'What a value becomes' {
    It 'replaces an account, a mailbox and a device identifier by pseudonyms' {
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'User:text', 'Mailbox:text', 'Device ID:text' -Rows @(, @('contoso\Alice', 'alice@contoso.com', 'ApplDevice0001'))
        $row = $run.Rows[0]
        $row[0] | Should -Match '^user-[0-9a-f]{10}$'
        $row[1] | Should -Match '^mbox-[0-9a-f]{10}@contoso\.com$'
        $row[2] | Should -Match '^device-[0-9a-f]{10}$'
        ($row -join ' ') | Should -Not -Match 'alice|ApplDevice'
    }

    It 'gives the same pseudonym to the same value whatever its letter case, and another one to another value' {
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'User:text', 'Mailbox:text' -Rows @(@('CONTOSO\Alice', 'Alice@Contoso.COM'), @('contoso\alice', 'alice@contoso.com'), @('contoso\bob', 'bob@contoso.com'))
        $run.Rows[0][0] | Should -BeExactly $run.Rows[1][0]
        $run.Rows[0][1] | Should -BeExactly $run.Rows[1][1]
        $run.Rows[0][0] | Should -Not -BeExactly $run.Rows[2][0]
        $run.Rows[0][1] | Should -Not -BeExactly $run.Rows[2][1]
    }

    It 'cuts IPv4 to /24 and IPv6 to /48, with brackets, a port, a mapped address or a zone' {
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows @(, @('10.2.86.239'))
        $run.Rows[0][0] | Should -BeExactly '10.2.86.0/24'
        $values = '198.51.100.42:25', '[2001:db8:1:2:3:4:5:6]:587', '::ffff:10.9.8.7', 'fe80::1%12', '10.1.2.3, 10.1.9.9'
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows ($values | ForEach-Object { , @($_) })
        $run.Rows[0][0] | Should -BeExactly '198.51.100.0/24'
        $run.Rows[1][0] | Should -BeExactly '2001:db8:1::/48'
        $run.Rows[2][0] | Should -BeExactly '10.9.8.0/24'
        $run.Rows[3][0] | Should -BeExactly 'fe80::/48'
        $run.Rows[4][0] | Should -BeExactly '10.1.2.0/24, 10.1.9.0/24'
    }

    It 'keeps another number of bits when asked, and refuses a number out of bounds' {
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows @(, @('10.2.86.239')) -Options @{ AnonymiseIpv4Bits = 16; AnonymiseIpv6Bits = 32 }
        $run.Rows[0][0] | Should -BeExactly '10.2.0.0/16'
        { Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows @(, @('10.2.86.239')) -Options @{ AnonymiseIpv4Bits = 4 } } | Should -Throw '*IPv4*'
        { Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows @(, @('10.2.86.239')) -Options @{ AnonymiseIpv6Bits = 200 } } | Should -Throw '*IPv6*'
    }

    It 'treats a value that is not an address, in a column of addresses, as a pseudonym and not as an address' {
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'Client IP:text' -Rows @(, @('printer-3rd-floor'))
        $run.Rows[0][0] | Should -Match '^ip-[0-9a-f]{10}$'
    }

    It 'keeps a collected server, even as an FQDN, and a pseudonym for any other host' {
        $run = Invoke-Unit -Dataset 'smtpclients' -Columns 'HELO:text', 'Servers:text' -Rows @(@('scan01.contoso.com', 'EX1, ex2'), @('EX1.corp.contoso.com', 'mx.partner.example'))
        $run.Rows[0][0] | Should -Match '^host-[0-9a-f]{10}$'
        $run.Rows[0][1] | Should -BeExactly 'EX1, EX2'
        $run.Rows[1][0] | Should -BeExactly 'EX1'
        $run.Rows[1][1] | Should -Match '^host-[0-9a-f]{10}$'
    }

    It 'keeps the default connectors of Exchange of a collected server and a pseudonym for a connector the administrator named' {
        $run = Invoke-Unit -Dataset 'smtpclients' -Columns 'Connectors:text' -Rows @(@('EX1\Default Frontend EX1'), @('EX2\Client Proxy EX2, EX1\Inbound from Fabrikam'), @('Intra-Organization SMTP Send Connector'), @('Outbound to Northwind'))
        $run.Rows[0][0] | Should -BeExactly 'EX1\Default Frontend EX1'
        $run.Rows[1][0] | Should -Match '^EX2\\Client Proxy EX2, EX1\\connector-[0-9a-f]{10}$'
        $run.Rows[2][0] | Should -BeExactly 'Intra-Organization SMTP Send Connector'
        $run.Rows[3][0] | Should -Match '^connector-[0-9a-f]{10}$'
    }

    It 'keeps the domain of an address when it is ours and groups the others' {
        $run = Invoke-Unit -Dataset 'messages' -Columns 'Sender:text', 'Recipients:list' -Rows @(, @('Bob@CONTOSO.com', [string[]]@('x@partner-owned.example', 'y@fabrikam.example', 'z@sub.fabrikam.example')))
        $run.Rows[0][0] | Should -Match '^mbox-[0-9a-f]{10}@contoso\.com$'
        $run.Rows[0][1][0] | Should -Match '^mbox-[0-9a-f]{10}@partner-owned\.example$'
        $run.Rows[0][1][1] | Should -Match '^mbox-[0-9a-f]{10}@external$'
        $run.Rows[0][1][2] | Should -Match '^mbox-[0-9a-f]{10}@external$'
        $run.Rows[0][1][1] | Should -Not -BeExactly $run.Rows[0][1][2]
    }

    It 'pseudonymises or keeps the external domains when asked, not case sensitive' {
        $rows = @(, @('x@fabrikam.example'))
        $pseudo = Invoke-Unit -Dataset 'messages' -Columns 'Sender:text' -Rows $rows -Options @{ AnonymiseExternalDomains = 'pSeUdOnYm' }
        $pseudo.Rows[0][0] | Should -Match '^mbox-[0-9a-f]{10}@domain-[0-9a-f]{10}\.example$'
        $keep = Invoke-Unit -Dataset 'messages' -Columns 'Sender:text' -Rows $rows -Options @{ AnonymiseExternalDomains = 'KEEP' }
        $keep.Rows[0][0] | Should -Match '^mbox-[0-9a-f]{10}@fabrikam\.example$'
        $group = Invoke-Unit -Dataset 'messages' -Columns 'Sender:text' -Rows $rows -Options @{ AnonymiseExternalDomains = 'group' }
        $group.Rows[0][0] | Should -Match '@external$'
        { Invoke-Unit -Dataset 'messages' -Columns 'Sender:text' -Rows $rows -Options @{ AnonymiseExternalDomains = 'None' } } | Should -Throw '*Group, Pseudonym or Keep*'
    }

    It 'transforms each item of a list with its count and keeps the words that stand for no value' {
        $run = Invoke-Unit -Dataset 'smtpclients' -Columns 'Senders:text', 'Authenticated users:text' -Rows @(, @('a@contoso.com x77, b@fabrikam.example x1', 'Not available'))
        $run.Rows[0][0] | Should -Match '^mbox-[0-9a-f]{10}@contoso\.com x77, mbox-[0-9a-f]{10}@external x1$'
        $run.Rows[0][1] | Should -BeExactly 'Not available'
        $run = Invoke-Unit -Dataset 'messages' -Columns 'Sender:text' -Rows @(, @('<>'))
        $run.Rows[0][0] | Should -BeExactly '<>'
    }

    It 'removes a subject and a free text, and the detail columns (timeline, route, transcript)' {
        $run = Invoke-Unit -Dataset 'messages' -Columns 'Subject:text', 'Message ID:text', 'Route:steps', 'SMTP transcripts:steps', 'Recipient results:text', 'Chronology:text' `
            -Rows @(, @('Salary review', '<abc@contoso.com>', @(, @(1, 'EX1', 'Tracking', 'RECEIVE', 'from secret.example')), @(, @(1, 'EX1', 'Receive', 'a')), '[{"address":"a@b"}]', '[1,2]'))
        foreach ($i in 0..5) { $run.Rows[0][$i] | Should -BeNullOrEmpty }
    }

    It 'rebuilds the protocol detail of a server and of a user from its parts and removes it when its shape is not the known one' {
        $run = Invoke-Unit -Dataset 'servers' -Columns 'Server:text', 'Protocol detail:steps' -Rows @(@('EX1', @(, @('Mapi', 326, 6))), @('EX1', @(, @('Mapi', 326, 6, 'secret'))), @('EX1', @(, @('Ma pi but secret', 1, 2))))
        $run.Rows[0][1][0][0] | Should -BeExactly 'Mapi'
        $run.Rows[0][1][0][1] | Should -Be 326
        $run.Rows[1][1] | Should -BeNullOrEmpty
        $run.Rows[2][1] | Should -BeNullOrEmpty
        $run = Invoke-Unit -Dataset 'users' -Columns 'User:text', 'Protocol detail:steps' -Rows @(, @('contoso\a', @(, @('Eas', 144, 0, 1795168158, 'EX1.contoso.com'))))
        $run.Rows[0][1][0][4] | Should -BeExactly 'EX1'
    }

    It 'keeps figures, times and fixed words as they are' {
        $run = Invoke-Unit -Dataset 'messages' -Columns 'First event:time', 'Status:text', 'Recipient count:num', 'Family:text' -Rows @(, @(1794996768, 'Delivered', 3, 'Delivered'))
        $run.Rows[0][0] | Should -Be 1794996768
        $run.Rows[0][1] | Should -BeExactly 'Delivered'
        $run.Rows[0][2] | Should -Be 3
    }

    It 'folds the external domains of the mail statistics into one row per side with the same totals' {
        $columns = 'Side:text', 'Domain:text:domain', 'Own:text', 'Messages:num', 'Share (%):num', 'Volume (bytes):num', 'Refused:num'
        $rows = @(@('Sender', 'contoso.com', 'yes', 80, 70.5, 1000, 1), @('Sender', 'a.example', 'no', 10, 8.5, 200, 0), @('Sender', 'b.example', 'no', 5, 4.25, 50, 2),
            @('Recipient', 'contoso.com', 'yes', 90, 90.0, 5000, 0), @('Recipient', 'c.example', 'no', 7, 7.0, 70, 3))
        $run = Invoke-Unit -Dataset 'mailstatsdomains' -Columns $columns -Rows $rows
        $run.Rows.Count | Should -Be 4
        $run.Rows[1][1] | Should -BeExactly 'external'
        $run.Rows[1][3] | Should -Be 15
        $run.Rows[1][4] | Should -Be 12.75
        $run.Rows[1][5] | Should -Be 250
        $run.Rows[1][6] | Should -Be 2
        $run.Rows[3][0] | Should -BeExactly 'Recipient'
        $run.Rows[3][3] | Should -Be 7
        $pseudo = Invoke-Unit -Dataset 'mailstatsdomains' -Columns $columns -Rows $rows -Options @{ AnonymiseExternalDomains = 'Pseudonym' }
        $pseudo.Rows.Count | Should -Be 5
        $pseudo.Rows[1][1] | Should -Match '^domain-[0-9a-f]{10}\.example$'
    }

    It 'folds the external domains of the description of the mail statistics and names the addresses that it lists' {
        $item = { param($d, $own, $m, $s, $b, $r) @{ domain = $d; own = $own; messages = $m; share = $s; bytes = $b; refused = $r } }
        $ext = @{ mailStatistics = @{ available = $true
            domains = @{ sender = @((& $item 'contoso.com' $true 80 0.7 1000 1), (& $item 'a.example' $false 10 0.0825 200 0), (& $item 'b.example' $false 5 0.0425 50 2)); recipient = @((& $item 'c.example' $false 7 1.0 70 3))
                other = @{ domains = 29; messages = 29 }; capped = $false; noSender = 0 }
            addresses = @{ sender = @(@{ address = 'ann@fabrikam.example'; messages = 4 }); recipient = @(@{ address = 'bob@contoso.com'; messages = 2 }) } } }
        $run = Invoke-Unit -Dataset 'daily' -Columns 'Day:text' -Rows @(, @('2026-11-18')) -Ext $ext
        $text = $run.Ext['mailStatistics'].ToJsonString()
        $d = $text | ConvertFrom-Json -AsHashtable
        @($d['domains']['sender']).Count | Should -Be 2
        $d['domains']['sender'][1]['domain'] | Should -BeExactly 'external'
        $d['domains']['sender'][1]['messages'] | Should -Be 15
        $d['domains']['sender'][1]['share'] | Should -Be 0.125
        $d['domains']['sender'][1]['bytes'] | Should -Be 250
        $d['domains']['sender'][1]['refused'] | Should -Be 2
        $d['domains']['sender'][0]['domain'] | Should -BeExactly 'contoso.com'
        $d['domains']['recipient'][0]['domain'] | Should -BeExactly 'external'
        $d['domains']['other']['domains'] | Should -Be 29
        $d['addresses']['sender'][0]['address'] | Should -Match '^mbox-[0-9a-f]{10}@external$'
        $d['addresses']['recipient'][0]['address'] | Should -Match '^mbox-[0-9a-f]{10}@contoso\.com$'
        $text | Should -Not -Match 'a\.example|b\.example|c\.example|ann@|bob@|fabrikam'
    }

    It 'survives hostile content: markup, quotes, separators, control characters and a megabyte of text' {
        $hostile = '<script>alert(1)</script>', 'a"b;c,d', "line1`r`nline2", "nul$([char]0)byte", ('x' * 1MB), (' ' * 5000 + 'x1'), 'a@b@c@d', '@', '\\', 'DOMAIN\'
        $run = Invoke-Unit -Dataset 'sessions' -Columns 'User:text', 'Mailbox:text', 'Device ID:text', 'Client IP:text' -Rows ($hostile | ForEach-Object { , @($_, $_, $_, $_) })
        $run.Rows.Count | Should -Be $hostile.Count
        foreach ($r in $run.Rows) { foreach ($cell in $r) { ([string]$cell).Length | Should -BeLessThan 200 } }
        ($run.Rows | ForEach-Object { $_ -join '|' }) -join '' | Should -Not -Match 'script|alert|line1|byte|xxxx'
    }

    It 'gives the same pseudonyms under another culture' {
        $options = @{ AnonymiseKeyMode = 'createfile'; AnonymiseKeyFile = (Join-Path (New-Folder 'key') 'culture.key') }
        $english = Invoke-Unit -Dataset 'sessions' -Columns 'User:text', 'Client IP:text' -Rows @(, @('contoso\i', '10.1.2.3')) -Options $options
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
        try { $french = Invoke-Unit -Dataset 'sessions' -Columns 'User:text', 'Client IP:text' -Rows @(, @('contoso\i', '10.1.2.3')) -Options @{ AnonymiseKeyMode = 'FILE'; AnonymiseKeyFile = $options.AnonymiseKeyFile } }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
        $french.Rows[0][0] | Should -BeExactly $english.Rows[0][0]
        $french.Rows[0][1] | Should -BeExactly '10.1.2.0/24'
    }

    It 'keeps the order and the count of a dataset that does not fit in the memory of the report' {
        $folder = New-Folder 'scratch'
        $scratch = [Activator]::CreateInstance($script:Assembly.GetType('ExchangeLogReport.ReportScratch', $true), [object[]]@([string]$folder, [long]20MB))
        try {
            $store = New-UnitStore
            try {
                $q = [ExchangeLogReport.ReportRequest]::new()
                $q.Anonymise = $true; $q.ConfiguredServers = [string[]]@('EX1'); $q.OutputFolder = New-Folder 'out'; $q.FilePrefix = 'u'
                $q.GetType().GetField('Scratch', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($q, $scratch)
                $set = [Activator]::CreateInstance([ExchangeLogReport.Dataset], [Reflection.BindingFlags]'NonPublic,Public,Instance', $null, [object[]]@('sessions', 'Sessions', $scratch), $null)
                [void]$set.Add('User', 'text'); [void]$set.Add('Requests', 'num')
                for ($i = 0; $i -lt 20000; $i++) { $set.Rows.Add([object[]]@("contoso\user$i", [long]$i)) }
                $set.Rows.GetType().GetProperty('OnDisk', [Reflection.BindingFlags]'NonPublic,Instance').GetValue($set.Rows) | Should -BeTrue -Because 'the rows must have been spilled to the work file'
                $x = [Activator]::CreateInstance($script:ContextType)
                $x.Store = $store; $x.Request = $q; $x.Result = [ExchangeLogReport.ReportResult]::new()
                $x.Sets = [Collections.Generic.List[ExchangeLogReport.Dataset]]::new(); $x.Sets.Add($set); $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
                Invoke-Hook $x
                $set.Rows.Count | Should -Be 20000
                $i = 0; $wrong = 0; $raw = 0
                foreach ($row in $set.Rows) { if ($row[1] -ne $i) { $wrong++ }; if ($row[0] -notmatch '^user-[0-9a-f]{10}$') { $raw++ }; $i++ }
                $wrong | Should -Be 0
                $raw | Should -Be 0
            } finally { $store.Dispose() }
        } finally { $scratch.Dispose() }
    }
}

Describe 'Closed on failure' {
    It 'stops on a column without a class that nobody reviewed, with the rows untouched and no value in the message' {
        $set = [ExchangeLogReport.Dataset]::new('invented', 'Invented')
        [void]$set.Add('Owner', 'text')
        $set.Rows.Add([object[]]@('contoso\secret-person'))
        $store = New-UnitStore
        try {
            $q = [ExchangeLogReport.ReportRequest]::new(); $q.Anonymise = $true; $q.OutputFolder = New-Folder 'out'
            $x = [Activator]::CreateInstance($script:ContextType)
            $x.Store = $store; $x.Request = $q; $x.Result = [ExchangeLogReport.ReportResult]::new()
            $x.Sets = [Collections.Generic.List[ExchangeLogReport.Dataset]]::new(); $x.Sets.Add($set); $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
            $message = $null
            try { Invoke-Hook $x } catch { $message = $_.Exception.Message }
            $message | Should -Match "column 'Owner' of 'invented' has no class"
            $message | Should -Not -Match 'secret-person'
            @($set.Rows)[0][0] | Should -BeExactly 'contoso\secret-person'
            @(Get-ChildItem -LiteralPath $q.OutputFolder).Count | Should -Be 0
        } finally { $store.Dispose() }
    }

    It 'stops on a column of a class it does not know, and on a detail column that has no class' {
        { Invoke-Unit -Dataset 'users' -Columns 'User:text:mystery' -Rows @(, @('a')) } | Should -Throw '*class this build does not know*'
        { Invoke-Unit -Dataset 'users' -Columns 'Timeline:steps' -Rows @(, @('a')) } | Should -Throw '*no class*'
    }

    It 'stops on a text of the description that has no declared class' {
        $ext = @{ newmodule = @{ available = $true; owner = 'contoso\secret-person'; count = 3 } }
        $message = $null
        try { Invoke-Unit -Dataset 'daily' -Columns 'Day:text' -Rows @(, @('2026-11-18')) -Ext $ext } catch { $message = $_.Exception.Message }
        $message | Should -Match "text at 'newmodule/owner'"
        $message | Should -Not -Match 'secret-person'
    }

    It 'accepts the size of the queue database: a server of the report keeps its name, another host is replaced, the figures are kept, a reason is dropped' {
        $points = @(@(1767225600, 5000, 9000, 20000), @(1767229200, 6000, $null, $null))
        $ext = @{ views = @{ queueDatabase = @{ available = $true; servers = @(@{ server = 'EX1'; since = 1767225600; stepHours = 1; latest = $points[1]; points = $points }, @{ server = 'stranger.example.net'; since = $null; stepHours = 1; latest = $null; points = @() }) } } }
        $run = Invoke-Unit -Dataset 'daily' -Columns 'Day:text' -Rows @(, @('2026-11-18')) -Ext $ext -Servers @('EX1', 'EX2')
        $answer = $run.Ext['views'].ToJsonString() | ConvertFrom-Json | Select-Object -ExpandProperty queueDatabase
        $answer.servers[0].server | Should -Be 'EX1'
        $answer.servers[1].server | Should -Not -Match 'stranger'
        $answer.servers[1].server | Should -Not -BeNullOrEmpty
        $answer.servers[0].points[0][1] | Should -Be 5000
        $answer.servers[0].points[1][1] | Should -Be 6000
        $answer.servers[0].latest[1] | Should -Be 6000
        $answer.servers[0].since | Should -Be 1767225600
        $off = Invoke-Unit -Dataset 'daily' -Columns 'Day:text' -Rows @(, @('2026-11-18')) -Ext @{ views = @{ queueDatabase = @{ available = $false; reason = 'Failed on contoso\secret-person' } } }
        ($off.Ext['views'].ToJsonString()) | Should -Not -Match 'secret-person'
    }

    It 'accepts the databases of the Health view: a server of the report keeps its name, a database name is replaced, the figures are kept' {
        $database = { param($server, $name) @{ server = $server; database = $name; day = 1767225600; bytes = 5000; free = 9000; total = 20000; logFree = 1; logTotal = 2; freePercent = 45; low = $false; readings = 8; growthPerWeek = 700; projection = 'Days'; daysLeft = 12; seriesStart = 1767225600; size = @(5000, $null, 6000); room = @(9000, $null, 8000) } }
        $ext = @{ views = @{ databases = @{ available = $true; lowFreeSpacePercent = 15; minDays = 7; windowDays = 28; since = 1767225600; databases = @((& $database 'EX1' 'Sales mailboxes'), (& $database 'stranger.example.net' 'DB02')) } } }
        $run = Invoke-Unit -Dataset 'daily' -Columns 'Day:text' -Rows @(, @('2026-11-18')) -Ext $ext -Servers @('EX1', 'EX2')
        $answer = $run.Ext['views'].ToJsonString() | ConvertFrom-Json | Select-Object -ExpandProperty databases
        $answer.databases[0].server | Should -Be 'EX1'
        $answer.databases[1].server | Should -Not -Match 'stranger'
        $answer.databases[0].database | Should -Not -Be 'Sales mailboxes'
        $answer.databases[0].database | Should -Not -BeNullOrEmpty
        $answer.databases[0].projection | Should -Be 'Days'
        $answer.databases[0].growthPerWeek | Should -Be 700
        $answer.databases[0].size[2] | Should -Be 6000
        $answer.databases[0].size[1] | Should -BeNullOrEmpty
    }

    It 'stops on a key file that is missing, empty or not a key, and writes no file' {
        $folder = New-Folder 'key'
        foreach ($case in @{ Name = 'missing'; Text = $null }, @{ Name = 'empty'; Text = '' }, @{ Name = 'short'; Text = 'ELR-ANON-KEY-1:AAAA' }, @{ Name = 'foreign'; Text = 'hello world' }) {
            $path = Join-Path $folder ($case.Name + '.key')
            if ($null -ne $case.Text) { [IO.File]::WriteAllText($path, $case.Text) }
            { Invoke-Report -Name 'nokey' -Options @{ AnonymiseKeyMode = 'File'; AnonymiseKeyFile = $path } } | Should -Throw '*No report was written*'
        }
        $folders = @(Get-ChildItem -LiteralPath $script:Work -Directory -Filter 'nokey*')
        $folders.Count | Should -Be 4
        foreach ($f in $folders) { @(Get-ChildItem -LiteralPath $f.FullName -Force -File | Where-Object { $_.Name -ne '.exl-report' }).Count | Should -Be 0 -Because 'neither a CSV file, nor the page, nor the work file is left' }
    }

    It 'stops on an option that is not one of its values, with no file' {
        { Invoke-Report -Name 'badopt' -Options @{ AnonymiseKeyMode = 'Sometimes' } } | Should -Throw '*PerExport, File or CreateFile*'
        { Invoke-Report -Name 'badopt' -Options @{ AnonymiseExternalDomains = 'Maybe' } } | Should -Throw '*Group, Pseudonym or Keep*'
        foreach ($f in @(Get-ChildItem -LiteralPath $script:Work -Directory -Filter 'badopt*')) { @(Get-ChildItem -LiteralPath $f.FullName -Force -File | Where-Object { $_.Name -ne '.exl-report' }).Count | Should -Be 0 }
    }

    It 'does not change a report that was not asked as anonymised' {
        $csv = Get-Csv $script:Clear.Folder 'Users'
        $csv[0].User | Should -Match '^contoso\\user'
        Test-Path -LiteralPath (Join-Path $script:Clear.Folder 'ExchangeLogs-Anonymisation.txt') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Clear.Folder 'ExchangeLogs-ClientAccess-Daily.csv') | Should -BeTrue
        $script:Clear.Result.Ext.ContainsKey('anonymised') | Should -BeFalse
    }
}

Describe 'The key' {
    BeforeAll {
        $script:KeyFolder = New-Folder 'keys'
        $script:KeyA = Join-Path $script:KeyFolder 'a.key'
        $script:KeyB = Join-Path $script:KeyFolder 'b.key'
        $script:ByA1 = Invoke-Report -Name 'keya1' -Options @{ AnonymiseKeyMode = 'CreateFile'; AnonymiseKeyFile = $script:KeyA }
        $script:ByA2 = Invoke-Report -Name 'keya2' -Options @{ AnonymiseKeyMode = 'File'; AnonymiseKeyFile = $script:KeyA }
        $script:ByB = Invoke-Report -Name 'keyb' -Options @{ AnonymiseKeyMode = 'CreateFile'; AnonymiseKeyFile = $script:KeyB }
        $script:Per2 = Invoke-Report -Name 'per2'
    }

    It 'is made for each export and written nowhere by default' {
        $key = Join-Path $script:Work 'must-not-exist.key'
        $run = Invoke-Report -Name 'perexport' -Options @{ AnonymiseKeyFile = $key }
        Test-Path -LiteralPath $key | Should -BeFalse
        @(Get-ChildItem -LiteralPath $run.Folder -Recurse -File | Where-Object { $_.Extension -in '.key' -or (Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue) -match 'ELR-ANON-KEY' }).Count | Should -Be 0
        (Get-Anonymised $run)['keyMode'] | Should -BeExactly 'PerExport'
        (Get-Anonymised $run)['keyId'] | Should -BeNullOrEmpty
    }

    It 'gives other pseudonyms to each export that has no key file' {
        $a = Get-Csv $script:Anon.Folder 'Users'
        $b = Get-Csv $script:Per2.Folder 'Users'
        $a.Count | Should -Be $b.Count
        $a[0].User | Should -Not -BeExactly $b[0].User
        $a[0].Mailbox | Should -Not -BeExactly $b[0].Mailbox
    }

    It 'is written when the operator asks, with its access restricted to SYSTEM, the administrators and the account that writes it' {
        Test-Path -LiteralPath $script:KeyA | Should -BeTrue
        [IO.File]::ReadAllText($script:KeyA) | Should -Match '^ELR-ANON-KEY-1:[A-Za-z0-9+/]{43}=\s*$'
        $acl = Get-Acl -LiteralPath $script:KeyA
        $acl.AreAccessRulesProtected | Should -BeTrue
        $allowed = 'S-1-5-18', 'S-1-5-32-544', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        foreach ($rule in $acl.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) { $rule.IdentityReference.Value | Should -BeIn $allowed }
        $script:ByA1.Result.Warnings | Should -BeNullOrEmpty
    }

    It 'gives the same pseudonyms to two exports made with the same key file and other ones with another key' {
        $a1 = Get-Csv $script:ByA1.Folder 'Users'; $a2 = Get-Csv $script:ByA2.Folder 'Users'; $b = Get-Csv $script:ByB.Folder 'Users'
        $a1.Count | Should -BeGreaterThan 10
        for ($i = 0; $i -lt $a1.Count; $i++) {
            $a2[$i].User | Should -BeExactly $a1[$i].User
            $a2[$i].Mailbox | Should -BeExactly $a1[$i].Mailbox
            $b[$i].User | Should -Not -BeExactly $a1[$i].User
        }
        $s1 = Get-Csv $script:ByA1.Folder 'ClientSessions'; $s2 = Get-Csv $script:ByA2.Folder 'ClientSessions'
        ($s1 | ForEach-Object { $_.'Device ID' }) -join ',' | Should -BeExactly (($s2 | ForEach-Object { $_.'Device ID' }) -join ',')
        (Get-Anonymised $script:ByA2)['keyId'] | Should -Match '^[0-9a-f]{8}$'
        (Get-Anonymised $script:ByA2)['keyId'] | Should -BeExactly (Get-Anonymised $script:ByA1)['keyId']
        (Get-Anonymised $script:ByB)['keyId'] | Should -Not -BeExactly (Get-Anonymised $script:ByA1)['keyId']
    }

    It 'warns when a key file inherits the permissions of its folder, and still works' {
        $path = Join-Path (New-Folder 'inherit') 'inherit.key'
        [IO.File]::WriteAllText($path, [IO.File]::ReadAllText($script:KeyA))
        $run = Invoke-Report -Name 'inherit' -Detailed $false -Options @{ AnonymiseKeyMode = 'File'; AnonymiseKeyFile = $path }
        @($run.Result.Warnings | Where-Object { $_ -like '*inherits the permissions*' }).Count | Should -Be 1
        $run.Result.Warnings -join ' ' | Should -Not -Match 'ELR-ANON-KEY'
    }

    It 'refuses a key file mode with no file name' {
        { Invoke-Report -Name 'nofile' -Detailed $false -Options @{ AnonymiseKeyMode = 'File'; AnonymiseKeyFile = '' } } | Should -Throw '*needs a key file*'
    }
}

Describe 'The demonstration database' {
    It 'leaves no value of a personal class in any file of the report' {
        $found = Find-Values (Get-OutputText $script:Anon.Folder) $script:Personal
        $script:Personal.Values.Count | Should -BeGreaterThan 150 -Because 'the clear report must have given many values to look for'
        $found | Should -BeNullOrEmpty -Because ('these values were found: ' + (($found | Select-Object -First 10) -join ', '))
    }

    It 'looks for the right things: the same search finds them in the clear report' {
        $found = Find-Values (Get-OutputText $script:Clear.Folder) $script:Personal
        $found.Count | Should -BeGreaterThan 150
    }

    It 'leaves no work file and no file of raw rows, and says what it wrote' {
        @(Get-ChildItem -LiteralPath $script:Anon.Folder -Recurse -Force -File | Where-Object { $_.Name -like '.report-*' -or $_.Extension -in '.tmp', '.sqlite', '.partial' }).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Anon.Folder 'ExchangeLogs-ClientAccess-Daily.csv') | Should -BeFalse
        $script:Anon.Result.Files.Path | Should -Contain (Join-Path $script:Anon.Folder 'ExchangeLogs-Anonymisation.txt')
        $script:Anon.Result.Files.Path | Should -Not -Contain (Join-Path $script:Anon.Folder 'ExchangeLogs-ClientAccess-Daily.csv')
    }

    It 'gives every distinct value its own pseudonym' {
        $clear = Get-Csv $script:Clear.Folder 'Users'; $anon = Get-Csv $script:Anon.Folder 'Users'
        ($anon.User | Select-Object -Unique).Count | Should -Be ($clear.User | Select-Object -Unique).Count
        ($anon.Mailbox | Select-Object -Unique).Count | Should -Be ($clear.Mailbox | Select-Object -Unique).Count
        $clearSessions = Get-Csv $script:Clear.Folder 'ClientSessions'; $anonSessions = Get-Csv $script:Anon.Folder 'ClientSessions'
        # A device identifier is not case sensitive: two spellings are one device.
        ($anonSessions.'Device ID' | Where-Object { $_ } | Select-Object -Unique).Count | Should -Be ($clearSessions.'Device ID' | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique).Count
    }

    It 'keeps the same pseudonym for the same account in every table' {
        $clearUsers = Get-Csv $script:Clear.Folder 'Users'; $anonUsers = Get-Csv $script:Anon.Folder 'Users'
        $map = @{}
        for ($i = 0; $i -lt $clearUsers.Count; $i++) { $map[$clearUsers[$i].User] = $anonUsers[$i].User }
        $clearSessions = Get-Csv $script:Clear.Folder 'ClientSessions'; $anonSessions = Get-Csv $script:Anon.Folder 'ClientSessions'
        for ($i = 0; $i -lt $clearSessions.Count; $i++) { if ($map.ContainsKey($clearSessions[$i].User)) { $anonSessions[$i].User | Should -BeExactly $map[$clearSessions[$i].User] } }
        $clearIssues = Get-Csv $script:Clear.Folder 'ClientAccess-Requests'; $anonIssues = Get-Csv $script:Anon.Folder 'ClientAccess-Requests'
        for ($i = 0; $i -lt $clearIssues.Count; $i++) { if ($map.ContainsKey($clearIssues[$i].User)) { $anonIssues[$i].User | Should -BeExactly $map[$clearIssues[$i].User] } }
    }

    It 'has the same rows and the same figures, times and fixed words as the clear report in every table' {
        foreach ($file in $script:CsvDatasets.Keys) {
            $dataset = $script:CsvDatasets[$file]
            $clear = @(Get-Csv $script:Clear.Folder $file); $anon = @(Get-Csv $script:Anon.Folder $file)
            if ($dataset -eq 'mailstatsdomains') { continue }
            $anon.Count | Should -Be $clear.Count -Because $file
            if ($clear.Count -eq 0) { continue }
            foreach ($column in $clear[0].PSObject.Properties.Name) {
                if ((Get-ColumnClass $dataset $column) -ne 'none') { continue }
                $a = ($clear | ForEach-Object { $_.$column }) -join "`n"; $b = ($anon | ForEach-Object { $_.$column }) -join "`n"
                if ($dataset -in 'smtpclients', 'smtpdestinations', 'smtp', 'mailstatsconnectors' -and $column -like 'Connector*') { continue }
                $b | Should -BeExactly $a -Because "$file / $column"
            }
        }
        $script:Anon.Result.Counts['users'] | Should -Be $script:Clear.Result.Counts['users']
        $script:Anon.Result.Counts['messages'] | Should -Be $script:Clear.Result.Counts['messages']
    }

    It 'writes the device of a client and of a session as a device pseudonym, and the cards and timelines of the devices not at all' {
        foreach ($file in 'Clients', 'ClientSessions') {
            $rows = @(Get-Csv $script:Anon.Folder $file)
            $rows.Count | Should -BeGreaterThan 0 -Because $file
            foreach ($column in 'Device', 'Device identifier') {
                $rows[0].PSObject.Properties.Name | Should -Contain $column -Because "$file / $column"
                $cells = @($rows | ForEach-Object { $_.$column } | Where-Object { $_ })
                $cells.Count | Should -BeGreaterThan 0 -Because "$file / $column"
                foreach ($cell in $cells) { $cell | Should -Match '^device-[0-9a-f]{10}$' -Because "$file / $column" }
            }
        }
        (Get-Csv $script:Anon.Folder 'Users')[0].PSObject.Properties.Name | Should -Not -Contain 'Devices'
        $devices = (Read-Meta $script:Anon.Folder).Meta['ext']['devices']
        $devices['available'] | Should -BeTrue
        foreach ($key in $devices.Keys) { if ($key -ne 'reason') { $devices[$key] | Should -Not -BeOfType [string] -Because $key } }
    }

    It 'keeps the totals of the domains of the mail statistics when it groups the external ones' {
        $clear = @(Get-Csv $script:Clear.Folder 'MailStatistics-Domains'); $anon = @(Get-Csv $script:Anon.Folder 'MailStatistics-Domains')
        foreach ($side in 'Sender', 'Recipient') {
            $c = @($clear | Where-Object Side -eq $side); $a = @($anon | Where-Object Side -eq $side)
            ($a | Measure-Object -Property Messages -Sum).Sum | Should -Be ($c | Measure-Object -Property Messages -Sum).Sum
            ($a | Measure-Object -Property 'Volume (bytes)' -Sum).Sum | Should -Be ($c | Measure-Object -Property 'Volume (bytes)' -Sum).Sum
            @($a | Where-Object Own -eq 'no').Count | Should -BeLessOrEqual 1
        }
        @($anon).Count | Should -Be @($clear).Count
    }

    It 'has the same figures in the description of the mail statistics, the queues and the coverage' {
        $numbers = {
            param($Node, [string]$Path, $Into)
            if ($Node -is [hashtable] -or $Node -is [Collections.IDictionary]) { foreach ($k in $Node.Keys) { & $numbers $Node[$k] "$Path/$k" $Into } }
            elseif ($Node -is [array] -or $Node -is [Collections.IList]) { $i = 0; foreach ($n in $Node) { & $numbers $n "$Path[$i]" $Into; $i++ } }
            elseif ($Node -is [ValueType] -and $Node -isnot [bool]) { $Into["$Path"] = $Node }
        }
        $clear = @{}; $anon = @{}
        $clearMeta = (Read-Meta $script:Clear.Folder).Meta['ext']; $anonMeta = (Read-Meta $script:Anon.Folder).Meta['ext']
        foreach ($module in 'queues', 'mailStatistics', 'onboarding') {
            & $numbers $clearMeta[$module] $module $clear; & $numbers $anonMeta[$module] $module $anon
        }
        $clear.Count | Should -BeGreaterThan 200
        foreach ($path in $clear.Keys) {
            if ($path -like 'mailStatistics/domains/*') { continue }
            $anon.ContainsKey($path) | Should -BeTrue -Because $path
            $anon[$path] | Should -Be $clear[$path] -Because $path
        }
    }

    It 'groups, names or keeps the external domains of the queues and of the statistics as asked, with nothing else changed' {
        $clearExt = (Read-Meta $script:Clear.Folder).Meta['ext']
        $external = @($clearExt['queues']['nextHops'] | ForEach-Object { $_['nextHop'] } | Where-Object { $_ -match '\.example$' })
        $external.Count | Should -BeGreaterThan 0
        $pseudo = Invoke-Report -Name 'pseudo' -Detailed $false -Options @{ AnonymiseExternalDomains = 'Pseudonym' }
        $keep = Invoke-Report -Name 'keep' -Detailed $false -Options @{ AnonymiseExternalDomains = 'Keep' }
        $pseudoText = Get-OutputText $pseudo.Folder; $keepText = Get-OutputText $keep.Folder; $groupText = Get-OutputText $script:Anon.Folder
        foreach ($domain in $external) {
            $groupText | Should -Not -Match ([regex]::Escape($domain))
            $pseudoText | Should -Not -Match ([regex]::Escape($domain))
            $keepText | Should -Match ([regex]::Escape($domain))
        }
        $pseudoText | Should -Match 'domain-[0-9a-f]{10}\.example'
        $personal = Get-PersonalValues $script:Clear -KeepDomains
        (Find-Values $pseudoText $personal) | Should -BeNullOrEmpty
        (Find-Values $keepText $personal) | Should -BeNullOrEmpty
    }

    It 'leaves nothing in the usage report either, and in an Edge Transport report' {
        $usage = Invoke-Report -Name 'usage' -Detailed $false
        (Find-Values (Get-OutputText $usage.Folder) $script:Personal) | Should -BeNullOrEmpty
        $edge = Invoke-Report -Name 'edge' -Edge $true
        (Find-Values (Get-OutputText $edge.Folder) $script:Personal) | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $edge.Folder 'ExchangeLogs-SmtpDestinations.csv') | Should -BeTrue
    }

    It 'does not carry the judgment of the servers to decommission in an export, whatever the list of the configuration holds' {
        $listed = @{ DecommissionServers = [string[]]@($script:Servers[0]) }
        $clear = Invoke-Report -Name 'decom-clear' -Detailed $false -Anonymise $false -Options $listed
        $anon = Invoke-Report -Name 'decom-anon' -Detailed $false -Options $listed
        $clearDecom = (Read-Meta $clear.Folder).Meta['ext']['decommission']
        $clearDecom['available'] | Should -BeTrue
        @($clearDecom['servers']).Count | Should -Be 1
        $anonDecom = (Read-Meta $anon.Folder).Meta['ext']['decommission']
        $anonDecom['available'] | Should -BeFalse
        @($anonDecom.Keys | Where-Object { $_ -notin 'available', 'reason' }).Count | Should -Be 0
        $anonDecom['reason'] | Should -BeNullOrEmpty
    }

    It 'leaves nothing in the summary of the e-mail, in the notes or in the rows of the servers' {
        $text = ($script:Anon.Result.Highlights | ConvertTo-Json -Depth 8) + ($script:Anon.Result.Notes -join "`n") + ($script:Anon.Result.ServerRows | ConvertTo-Json -Depth 6) + ($script:Anon.Result.Warnings -join "`n")
        (Find-Values $text $script:Personal) | Should -BeNullOrEmpty
        $clearHighlights = @($script:Clear.Result.Highlights)
        $clearHighlights.Count | Should -BeGreaterThan 0
        @($script:Anon.Result.Highlights).Count | Should -Be $clearHighlights.Count
        for ($i = 0; $i -lt $clearHighlights.Count; $i++) {
            $script:Anon.Result.Highlights[$i].Rows.Count | Should -Be $clearHighlights[$i].Rows.Count
            $script:Anon.Result.Highlights[$i].Total | Should -Be $clearHighlights[$i].Total
        }
        (Find-Values ($clearHighlights | ConvertTo-Json -Depth 8) $script:Personal).Count | Should -BeGreaterThan 0 -Because 'the clear summary does name users'
    }

    It 'replaces the users named by the filter of the report' {
        $name = (Get-Csv $script:Clear.Folder 'Users')[0].User
        $run = Invoke-Report -Name 'filtered' -Detailed $false -Users @($name.Split('\')[1])
        $meta = Read-Meta $run.Folder
        $meta.Meta['users'].Count | Should -Be 1
        $meta.Meta['users'][0] | Should -Match '^user-[0-9a-f]{10}$'
        $meta.Text | Should -Not -Match ([regex]::Escape($name.Split('\')[1]))
        $run.Request.Users[0] | Should -Match '^user-'
    }

    It 'gives the same pseudonyms in a report written under another culture' {
        $french = Invoke-Report -Name 'french' -Detailed $false -Culture 'fr-FR' -Options @{ AnonymiseKeyMode = 'File'; AnonymiseKeyFile = $script:KeyA }
        $a = @(Get-Csv $script:ByA1.Folder 'Users'); $f = @(Get-Csv $french.Folder 'Users')
        $f.Count | Should -Be $a.Count
        for ($i = 0; $i -lt $a.Count; $i++) { $f[$i].User | Should -BeExactly $a[$i].User }
        (Find-Values (Get-OutputText $french.Folder) $script:Personal) | Should -BeNullOrEmpty
    }
}

Describe 'The statement of the method' {
    It 'is in the notes of the page, in the description, in a file next to the CSV files and in the result' {
        $meta = (Read-Meta $script:Anon.Folder).Meta
        $meta['notes'][0] | Should -Match '^Anonymised export\.'
        $meta['notes'][0] | Should -Match 'pseudonyms'
        $meta['notes'][0] | Should -Match 'kept nowhere'
        $meta['ext']['anonymised']['method'] | Should -BeExactly 'HMAC-SHA256'
        $meta['ext']['anonymised']['externalDomains'] | Should -BeExactly 'Group'
        $meta['ext']['anonymised']['ipv4Bits'] | Should -Be 24
        $meta['ext']['anonymised']['pseudonyms']['user'] | Should -BeGreaterThan 10
        $meta['ext']['anonymised']['longerNames'] | Should -Be 0
        $file = [IO.File]::ReadAllText((Join-Path $script:Anon.Folder 'ExchangeLogs-Anonymisation.txt'))
        $file | Should -BeExactly ($meta['notes'][0] + "`r`n")
        $script:Anon.Result.Notes[0] | Should -BeExactly $meta['notes'][0]
        $script:Clear.Result.Notes -join ' ' | Should -Not -Match 'Anonymised export'
    }

    It 'says that the key is in the key file when it is' {
        $notes = (Read-Meta $script:ByA2.Folder).Meta['notes'][0]
        $notes | Should -Match 'key file'
        $notes | Should -Match (Get-Anonymised $script:ByA2)['keyId']
        $notes | Should -Not -Match 'kept nowhere'
    }
}

Describe 'The description of the modules' {
    It 'pseudonymises the host, the task account and the objects of the health data, and keeps its states and numbers' {
        $health = @{
            checkedUtc = '2026-11-20T10:00:00Z'; checkedOn = 'EXCH-ADMIN01'; by = 'CONTOSO\admin.joe'
            tasks = @(
                @{ name = 'Exchange Log Report - collect'; exists = $true; enabled = $true; lastRunUtc = '2026-11-20T09:00:00Z'; nextRunUtc = '2026-11-20T10:00:00Z'; lastResult = 2147943785; lastResultHex = '0x80070569'; missedRuns = 0; state = 'Fail'; case = 'Code80070569'
                    advice = 'Give this right to CONTOSO\svc-elr'; text = 'Task "Exchange Log Report - collect" could not start: its account (CONTOSO\svc-elr) is not allowed to run scheduled tasks on this computer.' }
                @{ name = 'Finance close task'; exists = $true; enabled = $false; lastRunUtc = $null; nextRunUtc = $null; lastResult = $null; lastResultHex = $null; missedRuns = 0; state = 'Warn'; case = 'Disabled'; advice = 'Enable it'; text = 'Task "Finance close task" is disabled.' })
            discover = @{ lastUtc = '2026-11-01T00:00:00Z'; ageDays = 19; stale = $true; by = 'CONTOSO\admin.joe'; unknown = @('Rule Salary Leak', '0f0e0d0c-aaaa-bbbb-cccc-111122223333'); messages = @(@{ case = 'UnknownObjects'; text = 'The logs name 2 connectors or transport rules that the last Discover does not know: Rule Salary Leak.' }) }
        } | ConvertTo-Json -Depth 8 -Compress
        $run = Invoke-Report -Name 'health' -Detailed $false -Health $health
        $text = Get-OutputText $run.Folder
        foreach ($leak in 'EXCH-ADMIN01', 'admin.joe', 'svc-elr', 'Salary Leak', '0f0e0d0c', 'Finance close', 'CONTOSO\\') { $text | Should -Not -Match ([regex]::Escape($leak)) -Because $leak }
        $h = (Read-Meta $run.Folder).Meta['ext']['health']
        $h['checkedOn'] | Should -Match '^computer-[0-9a-f]{10}$'
        $h['tasks'][0]['name'] | Should -BeExactly 'Exchange Log Report - collect'
        $h['tasks'][1]['name'] | Should -Match '^task-[0-9a-f]{10}$'
        $h['tasks'][0]['lastResultHex'] | Should -BeExactly '0x80070569'
        $h['tasks'][0]['lastResult'] | Should -Be 2147943785
        $h['tasks'][0]['state'] | Should -BeExactly 'Fail'
        $h['tasks'][0]['advice'] | Should -BeNullOrEmpty
        $h['tasks'][0]['text'] | Should -BeNullOrEmpty
        $h['discover']['unknown'][0] | Should -Match '^object-[0-9a-f]{10}$'
        $h['discover']['messages'][0]['case'] | Should -BeExactly 'UnknownObjects'
        $h['discover']['by'] | Should -Match '^user-'
        $h['discover']['ageDays'] | Should -Be 19
    }

    It 'stops when the health data holds a text that has no declared class' {
        $health = @{ checkedUtc = '2026-11-20T10:00:00Z'; tasks = @(@{ name = 'Exchange Log Report - collect'; owner = 'CONTOSO\secret-person' }) } | ConvertTo-Json -Depth 6 -Compress
        $message = $null
        try { Invoke-Report -Name 'badhealth' -Detailed $false -Health $health } catch { $message = $_.Exception.Message }
        $message | Should -Match ([regex]::Escape("text at 'health/tasks[]/owner'"))
        $message | Should -Not -Match 'secret-person'
    }

    It 'stops when a text that is kept holds a value that was replaced' {
        $ext = @{ views = @{ summary = @{ available = $true; caution = 'See the account contoso\alice and the mail of alice@contoso.com.' } } }
        $message = $null
        try { Invoke-Unit -Dataset 'users' -Columns 'User:text', 'Mailbox:text' -Rows @(, @('contoso\alice', 'alice@contoso.com')) -Ext $ext } catch { $message = $_.Exception.Message }
        $message | Should -Match 'holds a personal value'
        $message | Should -Not -Match 'alice'
    }

    It 'stops when a note of the report holds a value that was replaced' {
        $store = New-UnitStore
        try {
            $q = [ExchangeLogReport.ReportRequest]::new(); $q.Anonymise = $true; $q.OutputFolder = New-Folder 'out'
            $set = [ExchangeLogReport.Dataset]::new('users', 'Users'); [void]$set.Add('User', 'text'); $set.Rows.Add([object[]]@('contoso\alice'))
            $x = [Activator]::CreateInstance($script:ContextType)
            $x.Store = $store; $x.Request = $q; $x.Result = [ExchangeLogReport.ReportResult]::new(); $x.Result.Notes.Add('Failures of contoso\alice were counted.')
            $x.Sets = [Collections.Generic.List[ExchangeLogReport.Dataset]]::new(); $x.Sets.Add($set); $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
            { Invoke-Hook $x } | Should -Throw '*a note of the report holds a personal value*'
        } finally { $store.Dispose() }
    }
}

Describe 'Through the host' {
    It 'writes the anonymised export when the host allows it, and still refuses it while the build says it cannot' {
        $module = Get-Module ExchangeLogReport
        $settings = Import-ExlConfiguration -Path (Join-Path (Split-Path $script:Database -Parent) 'synthetic.config.psd1') -Root $script:Root
        $settings.Report.OutputPath = New-Folder 'host'
        $period = [pscustomobject]@{ StartMs = [DateTimeOffset]::UtcNow.AddDays(-4).ToUnixTimeMilliseconds(); EndMs = [DateTimeOffset]::UtcNow.AddDays(1).ToUnixTimeMilliseconds() }
        $store = Open-ExlStore -Settings $settings -ReadOnly
        try {
            & $module { $script:AnonymisationAvailable = $false }
            { New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Usage -Anonymised } | Should -Throw '*not available in this build*'
            & $module { $script:AnonymisationAvailable = $true }
            try { $report = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Detailed -Anonymised } finally { & $module { $script:AnonymisationAvailable = $false } }
        } finally { $store.Dispose() }
        $report.Ext['anonymised'].ToJsonString() | Should -Match '"externalDomains":"Group"'
        (Get-Csv $report.Folder 'Users')[0].User | Should -Match '^user-[0-9a-f]{10}$'
        (Find-Values (Get-OutputText $report.Folder) $script:Personal) | Should -BeNullOrEmpty
    }

    It 'keeps the account out of the folder name, works outside the report folder, and keeps the bits of the network that the configuration asks for' {
        $module = Get-Module ExchangeLogReport
        $settings = Import-ExlConfiguration -Path (Join-Path (Split-Path $script:Database -Parent) 'synthetic.config.psd1') -Root $script:Root
        $settings.Report.OutputPath = New-Folder 'host-folder'
        $settings.Storage.TempFolder = New-Folder 'host-tmp'
        $settings.Report.Anonymise.Ipv4Bits = 16
        $period = [pscustomobject]@{ StartMs = [DateTimeOffset]::UtcNow.AddDays(-4).ToUnixTimeMilliseconds(); EndMs = [DateTimeOffset]::UtcNow.AddDays(1).ToUnixTimeMilliseconds() }
        $store = Open-ExlStore -Settings $settings -ReadOnly
        try {
            & $module { $script:AnonymisationAvailable = $true }
            try {
                $limited = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Usage -Anonymised -User 'contoso\alice'
                $wide = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Detailed -Anonymised
            } finally { & $module { $script:AnonymisationAvailable = $false } }
        } finally { $store.Dispose() }
        (Split-Path $limited.Folder -Leaf) | Should -Not -Match 'alice'
        (Split-Path $limited.Folder -Leaf) | Should -Match '^ExchangeLogs_Usage_\d{8}-\d{4}_\d{8}-\d{4}_\d{6}_[0-9a-f]{8}$'
        foreach ($r in $limited, $wide) {
            $r.ScratchFolder | Should -BeExactly $settings.Storage.TempFolder
            $r.Folder.StartsWith($settings.Storage.TempFolder, [StringComparison]::OrdinalIgnoreCase) | Should -BeFalse
            @(Get-ChildItem -LiteralPath $r.Folder -Recurse -Force -Filter '.report-*').Count | Should -Be 0
        }
        @(Get-ChildItem -LiteralPath $settings.Storage.TempFolder -Force -Filter '.report-*').Count | Should -Be 0
        $networks = @((Get-Csv $wide.Folder 'Clients') | ForEach-Object { $_.'Client IPs' -split ',\s*' } | Where-Object { $_ })
        $networks.Count | Should -BeGreaterThan 0
        foreach ($n in $networks) { $n | Should -Match '^\d{1,3}\.\d{1,3}\.0\.0/16$' }
    }

    It 'removes the folder of a report that fails, and leaves the other reports alone' {
        $module = Get-Module ExchangeLogReport
        $settings = Import-ExlConfiguration -Path (Join-Path (Split-Path $script:Database -Parent) 'synthetic.config.psd1') -Root $script:Root
        $settings.Report.OutputPath = New-Folder 'host-failure'
        $settings.Storage.TempFolder = New-Folder 'host-failure-tmp'
        $period = [pscustomobject]@{ StartMs = [DateTimeOffset]::UtcNow.AddDays(-4).ToUnixTimeMilliseconds(); EndMs = [DateTimeOffset]::UtcNow.AddDays(1).ToUnixTimeMilliseconds() }
        $store = Open-ExlStore -Settings $settings -ReadOnly
        try {
            $clear = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Usage
            $settings.Report.Anonymise.KeyMode = 'File'
            $settings.Report.Anonymise.KeyFile = Join-Path $script:Work 'missing-key-file.key'
            & $module { $script:AnonymisationAvailable = $true }
            try { { New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Usage -Anonymised } | Should -Throw '*key file was not found*' }
            finally { & $module { $script:AnonymisationAvailable = $false } }
        } finally { $store.Dispose() }
        @(Get-ChildItem -LiteralPath $settings.Report.OutputPath -Directory).Count | Should -Be 1
        Test-Path -LiteralPath $clear.HtmlPath | Should -BeTrue
        @(Get-ChildItem -LiteralPath $settings.Storage.TempFolder -Force -Filter '.report-*').Count | Should -Be 0
    }
}
