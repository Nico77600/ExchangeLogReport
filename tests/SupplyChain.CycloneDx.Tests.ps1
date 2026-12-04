#Requires -Version 7.4
# The CycloneDX 1.6 SBOM written by tools\New-Sbom.ps1 next to the SPDX one, and its binding to the release by the attestation workflow.
# Nothing here uses the network or the owner's signing key. The CycloneDX schema is the vendored copy under .github\security\cyclonedx-1.6.
BeforeDiscovery {
    # The verifier script runs under python. A machine without it skips those cases, with the reason; a GitHub runner has it and never skips.
    $script:SkipPythonCases = -not (Get-Command python -CommandType Application -ErrorAction Ignore) -and ($env:GITHUB_ACTIONS -ne 'true')
    if ($script:SkipPythonCases) { Write-Warning 'The CycloneDX verifier cases are skipped: python not found on this machine.' }
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Split-Path $PSScriptRoot -Parent
    $script:Product = Get-Content -LiteralPath (Join-Path $script:Root 'product.json') -Raw | ConvertFrom-Json
    $script:SbomTool = Join-Path $script:Root 'tools\New-Sbom.ps1'
    $script:SchemaFolder = Join-Path $script:Root '.github\security\cyclonedx-1.6'
    $script:FixtureNumber = 0
    $script:StandInRuntime = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $script:Root 'package\lib\sqlite\Microsoft.Data.Sqlite.dll')).ProductVersion
    $script:Created = [datetime]::new(2026, 11, 20, 8, 30, 0, [DateTimeKind]::Utc)

    # A synthetic package folder: the shipped files used by the generator are stand-ins, the SQLite files are the real committed ones.
    function New-SbomFixture {
        $script:FixtureNumber++
        $path = Join-Path $TestDrive ('cdx-fixture-{0}' -f $script:FixtureNumber)
        foreach ($folder in 'powershell', 'sqlite-tools', 'lib') { [void][IO.Directory]::CreateDirectory((Join-Path $path $folder)) }
        [IO.File]::WriteAllText((Join-Path $path 'product.json'), ([IO.File]::ReadAllText((Join-Path $script:Root 'product.json')) -replace '"dotNetRuntimeVersion": "[^"]+"', ('"dotNetRuntimeVersion": "' + $script:StandInRuntime + '"')))
        [IO.File]::WriteAllText((Join-Path $path 'powershell\pwsh.exe'), 'synthetic executable placeholder')
        Copy-Item -LiteralPath (Join-Path $script:Root 'package\lib\sqlite\Microsoft.Data.Sqlite.dll') -Destination (Join-Path $path 'powershell\System.Private.CoreLib.dll')
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib\sqlite-tools\sqlite3.exe') -Destination (Join-Path $path 'sqlite-tools\sqlite3.exe')
        Copy-Item -LiteralPath (Join-Path $script:Root 'package\lib\sqlite') -Destination (Join-Path $path 'lib\sqlite') -Recurse
        $files = [Collections.Generic.List[string]]::new()
        $distribution = [Collections.Generic.List[string]]::new()
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $path 'lib\sqlite') -Recurse -File) {
            $files.Add("        @{ Path = '$($file.FullName.Substring($path.Length + 1))'; Sha256 = '$((Get-FileHash -LiteralPath $file.FullName).Hash)' }")
        }
        foreach ($relative in 'powershell\pwsh.exe', 'powershell\System.Private.CoreLib.dll', 'sqlite-tools\sqlite3.exe') {
            $distribution.Add("        @{ Path = '$relative'; Sha256 = '$((Get-FileHash -LiteralPath (Join-Path $path $relative)).Hash)' }")
        }
        # The engine assembly and its build record: stand-ins that carry what the generator reads (the record) and are listed as the signed manifest lists them.
        [void][IO.Directory]::CreateDirectory((Join-Path $path 'engine'))
        [IO.File]::WriteAllBytes((Join-Path $path 'engine\ExchangeLogReport.Engine.dll'), [byte[]](77, 90, 1, 2, 3, 4, 5, 6))
        $unsignedImage = ('AB' * 32)
        [IO.File]::WriteAllText((Join-Path $path 'engine\ExchangeLogReport.Engine.json'), (@{ version = [string]$script:Product.version; assemblyName = 'ExchangeLogReport.Engine'; unsignedSha256 = $unsignedImage; compiler = @{ version = '5.0.0-2.25567.12' } } | ConvertTo-Json -Depth 3))
        foreach ($relative in 'engine\ExchangeLogReport.Engine.dll', 'engine\ExchangeLogReport.Engine.json') {
            $files.Add("        @{ Path = '$relative'; Sha256 = '$((Get-FileHash -LiteralPath (Join-Path $path $relative)).Hash)' }")
        }
        $manifest = @('@{', "    Version = '$($script:Product.version)'", '    Files = @(') + $files + @('    )', '    DistributionFiles = @(') + $distribution + @('    )', '}')
        [IO.File]::WriteAllText((Join-Path $path 'PackageIntegrity.psd1'), ($manifest -join "`r`n"))
        $zip = Join-Path $TestDrive ('ExchangeLogReport-cdx-fixture-{0}.zip' -f $script:FixtureNumber)
        [IO.File]::WriteAllText($zip, "synthetic zip $script:FixtureNumber")
        [pscustomobject]@{ Package = $path; Zip = $zip }
    }

    # The vendored schema refers to two sibling schema files. The license list is inlined; the signature definition is not used by the
    # generator and is reduced to an object. Everything else is the upstream schema.
    function Get-CycloneDxSchemaText {
        $text = [IO.File]::ReadAllText((Join-Path $script:SchemaFolder 'bom-1.6.schema.json'))
        $licenses = (Get-Content -LiteralPath (Join-Path $script:SchemaFolder 'spdx.schema.json') -Raw | ConvertFrom-Json).enum | ConvertTo-Json -Compress
        $text = $text -replace '"\$ref"\s*:\s*"spdx\.schema\.json"', ('"type": "string", "enum": ' + $licenses)
        $text -replace '"\$ref"\s*:\s*"jsf-0\.82\.schema\.json#/definitions/signature"', '"type": "object"'
    }
    function Get-ComponentKey($Name, $Version, [string[]]$Sha256) { '{0}|{1}|{2}' -f $Name, $Version, (($Sha256 | Sort-Object) -join ',') }
}

Describe 'CycloneDX SBOM' {
    BeforeAll {
        $script:Fixture = New-SbomFixture
        $script:SpdxPath = & $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip -Created $script:Created
        $script:CdxPath = $script:Fixture.Zip + '.cdx.json'
        $script:CdxText = [IO.File]::ReadAllText($script:CdxPath)
        $script:Cdx = $script:CdxText | ConvertFrom-Json -Depth 20
        $script:Spdx = Get-Content -LiteralPath $script:SpdxPath -Raw | ConvertFrom-Json -Depth 20
        $script:Schema = Get-CycloneDxSchemaText
    }

    It 'is written next to the ZIP as the ZIP name plus .cdx.json and the call still returns only the SPDX path' {
        $script:SpdxPath | Should -BeExactly ($script:Fixture.Zip + '.spdx.json')
        @($script:SpdxPath).Count | Should -Be 1
        Test-Path -LiteralPath $script:CdxPath -PathType Leaf | Should -BeTrue
        $script:CdxText | Should -Not -Match '\r'
        $script:CdxText.EndsWith("`n") | Should -BeTrue
    }

    It 'validates against the CycloneDX 1.6 JSON schema' {
        Test-Json -Json $script:CdxText -Schema $script:Schema | Should -BeTrue
        $script:Cdx.bomFormat | Should -BeExactly 'CycloneDX'
        $script:Cdx.specVersion | Should -BeExactly '1.6'
        $script:Cdx.serialNumber | Should -Match '^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    }

    It 'is refused by the schema check when the document is damaged (the check is not vacuous)' {
        $damaged = [Collections.Generic.List[string]]::new()
        $damaged.Add(($script:CdxText -replace '"serialNumber": "urn:uuid:', '"serialNumber": "uuid:'))
        $damaged.Add(($script:CdxText -replace '"specVersion": "1\.6",\s*', ''))
        $damaged.Add(($script:CdxText -replace '"bomFormat": "CycloneDX"', '"bomFormat": "Other"'))
        $damaged.Add(($script:CdxText -replace '"id": "MIT"', '"id": "Not-A-License"'))
        $damaged.Add(($script:CdxText -replace '"alg": "SHA-256"', '"alg": "MD-0"'))
        $damaged.Add(($script:CdxText -replace '"type": "library"', '"type": "gadget"'))
        $damaged.Add(($script:CdxText -replace '"version": 1,', '"version": "one",'))
        foreach ($text in $damaged) {
            $text | Should -Not -BeExactly $script:CdxText
            Test-Json -Json $text -Schema $script:Schema -ErrorAction SilentlyContinue | Should -BeFalse
        }
    }

    It 'lists exactly the components of the SPDX document, with the same versions, checksums and licenses' {
        $fromSpdx = foreach ($package in $script:Spdx.packages) {
            Get-ComponentKey $package.name ($package.PSObject.Properties['versionInfo'] ? $package.versionInfo : $null) @($package.PSObject.Properties['checksums'] ? $package.checksums.checksumValue : @())
        }
        $components = @($script:Cdx.metadata.component) + @($script:Cdx.components)
        $fromCdx = foreach ($component in $components) {
            Get-ComponentKey $component.name ($component.PSObject.Properties['version'] ? $component.version : $null) @($component.PSObject.Properties['hashes'] ? ($component.hashes | Where-Object alg -EQ 'SHA-256').content : @())
        }
        @($fromCdx).Count | Should -Be @($script:Spdx.packages).Count
        @($fromCdx | Sort-Object) | Should -Be @($fromSpdx | Sort-Object)
        foreach ($package in $script:Spdx.packages) {
            $component = $components | Where-Object 'bom-ref' -EQ $package.SPDXID
            $component | Should -Not -BeNullOrEmpty -Because $package.name
            $component.name | Should -BeExactly $package.name
            if ($package.licenseDeclared -eq 'MIT' -or $package.licenseDeclared -eq 'Apache-2.0') { $component.licenses[0].license.id | Should -BeExactly $package.licenseDeclared }
            $purl = @($package.PSObject.Properties['externalRefs'] ? ($package.externalRefs | Where-Object referenceType -EQ 'purl').referenceLocator : @())
            if ($purl.Count) { $component.purl | Should -BeExactly $purl[0] }
            if ($package.downloadLocation -ne 'NOASSERTION') { @($component.externalReferences | Where-Object type -EQ 'distribution').url | Should -Contain $package.downloadLocation }
        }
    }

    It 'binds the root component to the ZIP bytes, the version and the tool that wrote it' {
        $root = $script:Cdx.metadata.component
        $zipSha256 = (Get-FileHash -LiteralPath $script:Fixture.Zip -Algorithm SHA256).Hash.ToLowerInvariant()
        $zipSha512 = (Get-FileHash -LiteralPath $script:Fixture.Zip -Algorithm SHA512).Hash.ToLowerInvariant()
        ($root.hashes | Where-Object alg -EQ 'SHA-256').content | Should -BeExactly $zipSha256
        ($root.hashes | Where-Object alg -EQ 'SHA-512').content | Should -BeExactly $zipSha512
        $root.version | Should -BeExactly $script:Product.version
        $root.type | Should -BeExactly 'application'
        $root.purl | Should -BeExactly ('pkg:github/Nico77600/ExchangeLogReport@v' + $script:Product.version)
        $script:Cdx.serialNumber | Should -BeExactly ('urn:uuid:{0}-{1}-{2}-{3}-{4}' -f $zipSha256.Substring(0, 8), $zipSha256.Substring(8, 4), $zipSha256.Substring(12, 4), $zipSha256.Substring(16, 4), $zipSha256.Substring(20, 12))
        $script:CdxText | Should -Match '"timestamp": "2026-11-20T08:30:00Z"'
        $script:Cdx.metadata.tools.components[0].name | Should -Match 'New-Sbom'
        $script:Cdx.metadata.lifecycles[0].phase | Should -BeExactly 'build'
        ($script:Cdx.metadata.properties | Where-Object name -EQ 'exl:generation-context').value | Should -Match 'signed manifest'
    }

    It 'has unique references and a dependency graph that matches the SPDX relationships' {
        $components = @($script:Cdx.metadata.component) + @($script:Cdx.components)
        $references = @($components.'bom-ref')
        @($references | Select-Object -Unique).Count | Should -Be $references.Count
        @($script:Cdx.dependencies).Count | Should -Be $references.Count
        foreach ($dependency in $script:Cdx.dependencies) {
            $references | Should -Contain $dependency.ref
            foreach ($target in @($dependency.dependsOn)) { $references | Should -Contain $target }
        }
        $edges = foreach ($dependency in $script:Cdx.dependencies) { foreach ($target in @($dependency.dependsOn)) { '{0}>{1}' -f $dependency.ref, $target } }
        $contains = foreach ($relationship in $script:Spdx.relationships | Where-Object relationshipType -In 'CONTAINS', 'DEPENDS_ON') { '{0}>{1}' -f $relationship.spdxElementId, $relationship.relatedSpdxElement }
        @($edges | Sort-Object) | Should -Be @($contains | Sort-Object)
        ($script:Cdx.dependencies | Where-Object ref -EQ $script:Cdx.metadata.component.'bom-ref').dependsOn.Count | Should -BeGreaterThan 3
    }

    It 'is byte-identical for the same inputs under fr-FR and the invariant culture' {
        $outputs = foreach ($culture in 'fr-FR', 'en-US') {
            $previous = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($culture)
                $folder = Join-Path $TestDrive "culture-$culture"
                [void][IO.Directory]::CreateDirectory($folder)
                [void](& $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip -Created $script:Created `
                        -OutputPath (Join-Path $folder 'a.spdx.json') -CycloneDxPath (Join-Path $folder 'a.cdx.json'))
                [IO.File]::ReadAllText((Join-Path $folder 'a.cdx.json'))
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
        }
        $outputs[0] | Should -BeExactly $outputs[1]
        $outputs[0] | Should -BeExactly $script:CdxText
    }

    It 'never overwrites either file and writes neither when one of them exists' {
        { & $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip } | Should -Throw '*never overwritten*'
        $other = New-SbomFixture
        [IO.File]::WriteAllText($other.Zip + '.cdx.json', 'existing')
        { & $script:SbomTool -PackageRoot $other.Package -ZipPath $other.Zip } | Should -Throw '*never overwritten*'
        Test-Path -LiteralPath ($other.Zip + '.spdx.json') | Should -BeFalse
        [IO.File]::ReadAllText($other.Zip + '.cdx.json') | Should -BeExactly 'existing'
        $third = New-SbomFixture
        [IO.File]::WriteAllText($third.Zip + '.spdx.json', 'existing')
        { & $script:SbomTool -PackageRoot $third.Package -ZipPath $third.Zip } | Should -Throw '*never overwritten*'
        Test-Path -LiteralPath ($third.Zip + '.cdx.json') | Should -BeFalse
    }

    It 'follows -OutputPath and -CycloneDxPath and refuses one path for both documents' {
        $fixture = New-SbomFixture
        $folder = Join-Path $TestDrive 'paths'
        [void][IO.Directory]::CreateDirectory($folder)
        $spdx = & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -OutputPath (Join-Path $folder 'one.zip.spdx.json')
        $spdx | Should -BeExactly (Join-Path $folder 'one.zip.spdx.json')
        Test-Path -LiteralPath (Join-Path $folder 'one.zip.cdx.json') | Should -BeTrue
        Test-Path -LiteralPath ($fixture.Zip + '.cdx.json') | Should -BeFalse
        [void](& $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -OutputPath (Join-Path $folder 'two.json') -CycloneDxPath (Join-Path $folder 'two.cdx'))
        Test-Path -LiteralPath (Join-Path $folder 'two.cdx') | Should -BeTrue
        { & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -OutputPath (Join-Path $folder 'same.json') -CycloneDxPath (Join-Path $folder 'SAME.json') } |
            Should -Throw '*different paths*'
    }

    It 'describes a continuous-integration build as such, without a download location, and still validates' {
        $fixture = New-SbomFixture
        $path = & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -Unsigned
        $text = [IO.File]::ReadAllText(($path -replace '\.spdx\.json$', '.cdx.json'))
        Test-Json -Json $text -Schema $script:Schema | Should -BeTrue
        $document = $text | ConvertFrom-Json -Depth 20
        @($document.metadata.component.externalReferences | Where-Object type -EQ 'distribution').Count | Should -Be 0
        ($document.metadata.properties | Where-Object name -EQ 'exl:generation-context').value | Should -Match 'continuous-integration'
    }
}

Describe 'Attestation workflow: CycloneDX SBOM' {
    BeforeAll {
        $script:Attest = [IO.File]::ReadAllText((Join-Path $script:Root '.github\workflows\attest-release.yml')) -replace "`r`n", "`n"
        $script:AttestJob = $script:Attest.Substring($script:Attest.IndexOf("`n  attest:`n"))
        $script:Python = Get-Command python -ErrorAction SilentlyContinue
        $script:Fixture = New-SbomFixture
        $script:SpdxFile = & $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip -Created $script:Created
        $script:CdxFile = $script:Fixture.Zip + '.cdx.json'
        $script:ZipSha256 = (Get-FileHash -LiteralPath $script:Fixture.Zip -Algorithm SHA256).Hash.ToLowerInvariant()
    }

    It 'attests the CycloneDX asset as its own subject, only when the release carries one and after the ZIP' {
        $script:AttestJob | Should -Match "if: \$\{\{ steps\.verify\.outputs\.cdx_count != '0' \}\}"
        $script:AttestJob | Should -Match "subject-path: 'dist-cdx/\*\.cdx\.json'"
        $script:AttestJob | Should -Match 'cdx_count='
        $script:AttestJob.IndexOf('name: Generate attestation for the verified distributed ZIP bytes') | Should -BeLessThan $script:AttestJob.IndexOf('name: Generate attestation for the verified CycloneDX SBOM')
        $script:AttestJob | Should -Match 'An SBOM asset has no matching ZIP asset'
        $script:AttestJob | Should -Match 'cdx_assets\) != \(assets, sbom_assets, cdx_assets\)|release_assets\(release_id\) != \(assets, sbom_assets, cdx_assets\)'
        $script:AttestJob | Should -Match 'has an SPDX SBOM and no CycloneDX one'
        $script:AttestJob | Should -Not -Match 'uses: actions/checkout|compare_release_source|tagged-source'
    }

    It 'keeps every action pinned to a full commit and adds none' {
        $uses = [regex]::Matches($script:Attest, '(?m)^\s*uses: (?<name>[^@\s]+)@(?<ref>\S+)')
        $uses.Count | Should -BeGreaterThan 0
        foreach ($use in $uses) { $use.Groups['ref'].Value | Should -Match '^[0-9a-f]{40}$' -Because $use.Groups['name'].Value }
        @($uses | ForEach-Object { $_.Groups['name'].Value } | Select-Object -Unique | Sort-Object) | Should -Be @('actions/attest', 'actions/checkout')
    }

    Context 'the verifier on documents written by the generator and on hostile documents' -Skip:$script:SkipPythonCases {
        BeforeAll {
            $script:Verify = @'
import json
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text(encoding="utf-8")
text = text[text.index("\n  attest:\n"):]
match = re.search(r"(?ms)^          import hashlib\r?\n.*?^          PY\r?$", text)
assert match, "The reviewed inline verifier must remain inspectable"
source = "\n".join(line[10:] for line in match.group(0).splitlines()[:-1])
namespace = {}
exec(compile(source.split("# Runtime entrypoint:")[0], "verifier", "exec"), namespace)
check = namespace["check_cyclonedx"]
spdx = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
cdx = json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))
digest = sys.argv[4]
version = sys.argv[5]

def refused(document, spdx_document=spdx, zip_digest=digest, release=version):
    try:
        check(document, spdx_document, zip_digest, release)
    except SystemExit:
        return True
    return False

def copy():
    return json.loads(json.dumps(cdx))

check(copy(), spdx, digest, version)
check(copy(), None, digest, version)
cases = {}
cases["wrong format"] = lambda d: d.update(bomFormat="Other")
cases["wrong spec version"] = lambda d: d.update(specVersion="1.5")
cases["no metadata"] = lambda d: d.pop("metadata")
cases["metadata is a list"] = lambda d: d.update(metadata=[])
cases["root hash changed"] = lambda d: d["metadata"]["component"]["hashes"][0].update(content="0" * 64)
cases["root hash removed"] = lambda d: d["metadata"]["component"].pop("hashes")
cases["root version changed"] = lambda d: d["metadata"]["component"].update(version="0.0.1")
cases["component dropped"] = lambda d: d["components"].pop()
cases["component added"] = lambda d: d["components"].append({"type": "library", "bom-ref": "extra", "name": "extra", "version": "1"})
cases["component version changed"] = lambda d: d["components"][0].update(version="9.9.9")
cases["component hash changed"] = lambda d: d["components"][0]["hashes"][0].update(content="f" * 64)
cases["duplicate reference"] = lambda d: d["components"][0].update({"bom-ref": d["metadata"]["component"]["bom-ref"]})
cases["missing reference"] = lambda d: d["components"][0].pop("bom-ref")
cases["unknown dependency"] = lambda d: d["dependencies"].append({"ref": "nowhere", "dependsOn": []})
cases["unknown target"] = lambda d: d["dependencies"][0].update(dependsOn=["nowhere"])
cases["components is a string"] = lambda d: d.update(components="x")
cases["hashes is a string"] = lambda d: d["components"][0].update(hashes="x")
cases["dependsOn is a string"] = lambda d: d["dependencies"][0].update(dependsOn="x")
for name, damage in cases.items():
    document = copy()
    damage(document)
    assert refused(document), "accepted: " + name
assert refused([]), "accepted a list"
assert refused(copy(), spdx, "1" * 64), "accepted another ZIP digest"
assert refused(copy(), spdx, None), "accepted a missing ZIP digest"
assert refused(copy(), spdx, digest, "0.0.1"), "accepted another release version"
other = json.loads(json.dumps(spdx))
other["packages"].pop()
assert refused(copy(), other), "accepted a component list that differs from the SPDX one"
print("accepted the generated document; refused %d damaged documents" % (len(cases) + 6))
'@
            $script:VerifyFile = Join-Path $TestDrive 'verify-cyclonedx.py'
            [IO.File]::WriteAllText($script:VerifyFile, $script:Verify.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($false))
        }

        It 'accepts the documents of the generator and refuses damaged, mismatched and hostile ones' {
            $python = Get-Command python -ErrorAction Stop
            $output = & $python.Source -I $script:VerifyFile (Join-Path $script:Root '.github\workflows\attest-release.yml') $script:SpdxFile $script:CdxFile $script:ZipSha256 $script:Product.version 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
            ($output -join "`n") | Should -Match 'accepted the generated document'
        }
    }
}

Describe 'Vendored CycloneDX schema' {
    It 'is recorded with the hashes of the upstream bytes' {
        $source = [IO.File]::ReadAllText((Join-Path $script:SchemaFolder 'SOURCE.txt'))
        $source | Should -Match 'github\.com/CycloneDX/specification'
        $source | Should -Match 'Apache-2\.0'
        foreach ($name in 'bom-1.6.schema.json', 'spdx.schema.json') {
            # The checkout may convert line endings: the upstream bytes use LF.
            $bytes = [IO.File]::ReadAllBytes((Join-Path $script:SchemaFolder $name))
            $text = [Text.Encoding]::UTF8.GetString($bytes).Replace("`r`n", "`n")
            $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text))).ToLowerInvariant()
            $source | Should -Match ([regex]::Escape($name) + '\s+' + $hash) -Because $name
        }
    }
}

Describe 'Release ZIP comparison' {
    BeforeAll {
        $script:Compare = Join-Path $script:Root '.github\scripts\Compare-ReleaseZips.ps1'
        $script:SignatureBlock = "`r`n# SIG # Begin signature block`r`n# {0}`r`n# SIG # End signature block`r`n"
        # Entries are written in the order given; a value of $null makes a directory entry.
        function New-TestZip([string]$Path, [System.Collections.Specialized.OrderedDictionary]$Entries, [datetime]$Time = [datetime]::new(2026, 11, 1, 10, 0, 0)) {
            $stream = [IO.File]::Create($Path)
            try {
                $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
                try {
                    foreach ($name in $Entries.Keys) {
                        $entry = $archive.CreateEntry($name)
                        $entry.LastWriteTime = [datetimeoffset]::new($Time)
                        if ($null -ne $Entries[$name]) {
                            $bytes = $Entries[$name] -is [byte[]] ? $Entries[$name] : [Text.Encoding]::UTF8.GetBytes([string]$Entries[$name])
                            $out = $entry.Open()
                            try { $out.Write($bytes, 0, $bytes.Length) } finally { $out.Dispose() }
                        }
                    }
                } finally { $archive.Dispose() }
            } finally { $stream.Dispose() }
        }
        function New-Entries([string]$Signature = 'one', [string]$Body = '# script body') {
            [ordered]@{
                'pkg/' = $null
                'pkg/run.ps1' = $Body + ($script:SignatureBlock -f $Signature)
                'pkg/PackageIntegrity.psd1' = "@{ Version = '1' }" + ($script:SignatureBlock -f $Signature)
                'pkg/src/Engine.cs' = '// source'
                'pkg/powershell/pwsh.exe' = [byte[]](0..255)
            }
        }
    }

    It 'says Identical for the same bytes' {
        $a = Join-Path $TestDrive 'same-a.zip'
        New-TestZip $a (New-Entries)
        $b = Join-Path $TestDrive 'same-b.zip'
        Copy-Item -LiteralPath $a -Destination $b
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip $b
        $result.Verdict | Should -BeExactly 'Identical'
        $result.IdenticalEntries | Should -Be 4
    }

    It 'says EquivalentPayload when only entry timestamps differ, and counts them' {
        $a = Join-Path $TestDrive 'time-a.zip'
        $b = Join-Path $TestDrive 'time-b.zip'
        New-TestZip $a (New-Entries)
        New-TestZip $b (New-Entries) ([datetime]::new(2026, 11, 2, 12, 0, 0))
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip $b
        $result.Verdict | Should -BeExactly 'EquivalentPayload'
        $result.EntryTimestampDifferences | Should -Be 4
        $result.DirectoryTimestampDifferences | Should -Be 1
        $result.SignatureOnlyEntries | Should -HaveCount 0
        $result.DifferentEntries | Should -HaveCount 0
    }

    It 'says EquivalentPayload when two seals differ only inside the signature blocks, and names those entries' {
        $a = Join-Path $TestDrive 'seal-a.zip'
        $b = Join-Path $TestDrive 'seal-b.zip'
        New-TestZip $a (New-Entries 'first')
        New-TestZip $b (New-Entries 'second')
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip $b -FailOnDifference
        $result.Verdict | Should -BeExactly 'EquivalentPayload'
        @($result.SignatureOnlyEntries) | Should -Be @('pkg/PackageIntegrity.psd1', 'pkg/run.ps1')
        $result.DifferentEntries | Should -HaveCount 0
        $result.IdenticalEntries | Should -Be 2
    }

    It 'says Different when a signed file changes before its signature block' {
        $a = Join-Path $TestDrive 'body-a.zip'
        $b = Join-Path $TestDrive 'body-b.zip'
        New-TestZip $a (New-Entries 'first')
        New-TestZip $b (New-Entries 'first' '# script body, changed')
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip $b
        $result.Verdict | Should -BeExactly 'Different'
        @($result.DifferentEntries) | Should -Be @('pkg/run.ps1')
        { & $script:Compare -ReferenceZip $a -DifferenceZip $b -FailOnDifference } | Should -Throw '*differ outside their signature blocks*'
    }

    It 'says Different for a changed binary, an unsigned text change, a missing entry and an extra entry' {
        $a = Join-Path $TestDrive 'set-a.zip'
        New-TestZip $a (New-Entries)
        $changedBinary = New-Entries
        $changedBinary['pkg/powershell/pwsh.exe'] = [byte[]](1..255)
        $changedText = New-Entries
        $changedText['pkg/src/Engine.cs'] = '// source, changed'
        $missing = New-Entries
        $missing.Remove('pkg/src/Engine.cs')
        $extra = New-Entries
        $extra['pkg/extra.txt'] = 'extra'
        $index = 0
        foreach ($case in $changedBinary, $changedText, $missing, $extra) {
            $index++
            $b = Join-Path $TestDrive "set-b$index.zip"
            New-TestZip $b $case
            (& $script:Compare -ReferenceZip $a -DifferenceZip $b).Verdict | Should -BeExactly 'Different' -Because "case $index"
        }
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip (Join-Path $TestDrive 'set-b3.zip')
        @($result.OnlyInReference) | Should -Be @('pkg/src/Engine.cs')
        @((& $script:Compare -ReferenceZip $a -DifferenceZip (Join-Path $TestDrive 'set-b4.zip')).OnlyInDifference) | Should -Be @('pkg/extra.txt')
    }

    It 'does not treat a signature marker on one side only as a signature-only difference' {
        $a = Join-Path $TestDrive 'marker-a.zip'
        $b = Join-Path $TestDrive 'marker-b.zip'
        New-TestZip $a (New-Entries 'first')
        $stripped = New-Entries 'first'
        $stripped['pkg/run.ps1'] = '# script body'
        New-TestZip $b $stripped
        (& $script:Compare -ReferenceZip $a -DifferenceZip $b).Verdict | Should -BeExactly 'Different'
    }

    It 'writes a JSON record to a new file only, and never extracts or runs an entry (hostile names are only compared)' {
        $hostile = [ordered]@{ '../outside.txt' = 'x'; 'C:/absolute.txt' = 'y'; 'pkg/run.ps1' = '# body' }
        $a = Join-Path $TestDrive 'host-a.zip'
        $b = Join-Path $TestDrive 'host-b.zip'
        New-TestZip $a $hostile
        New-TestZip $b $hostile
        $record = Join-Path $TestDrive 'record.json'
        $result = & $script:Compare -ReferenceZip $a -DifferenceZip $b -OutputPath $record
        $result.Verdict | Should -BeExactly 'Identical'
        $json = Get-Content -LiteralPath $record -Raw | ConvertFrom-Json
        $json.Verdict | Should -BeExactly 'Identical'
        $json.Reference.Sha256 | Should -Match '^[0-9a-f]{64}$'
        Test-Path -LiteralPath (Join-Path (Split-Path $TestDrive -Parent) 'outside.txt') | Should -BeFalse
        Test-Path -LiteralPath 'C:\absolute.txt' | Should -BeFalse
        { & $script:Compare -ReferenceZip $a -DifferenceZip $b -OutputPath $record } | Should -Throw '*never overwritten*'
        { & $script:Compare -ReferenceZip (Join-Path $TestDrive 'missing.zip') -DifferenceZip $b } | Should -Throw '*does not exist*'
    }
}

Describe 'On-demand suites script' {
    BeforeAll {
        $script:Suites = Join-Path $script:Root '.github\scripts\Invoke-OnDemandSuites.ps1'
        $script:PackageStandIn = Join-Path $TestDrive 'package'
        [void][IO.Directory]::CreateDirectory((Join-Path $script:PackageStandIn 'powershell'))
        [IO.File]::WriteAllText((Join-Path $script:PackageStandIn 'powershell\pwsh.exe'), 'placeholder')
    }

    It 'parses without errors and keeps its parameters' {
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($script:Suites, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $names = $ast.ParamBlock.Parameters.Name.VariablePath.UserPath
        $names | Should -Be @('PackageRoot', 'OutputPath', 'SealedRelease', 'DevelopmentMode', 'SkipBrowser')
    }

    It 'refuses a folder that is not a package, a record inside the repository, an existing record and a sealed development build' {
        # The record folders are outside the repository, whatever the folder of the temporary files is: the CI run puts that one inside it.
        $outside = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('ExchangeLogReport-tests-' + [guid]::NewGuid().ToString('N'))
        try {
            { & $script:Suites -PackageRoot (Join-Path $TestDrive 'nothing') -OutputPath (Join-Path $outside 'out1') } | Should -Throw '*no powershell\pwsh.exe*'
            { & $script:Suites -PackageRoot $script:PackageStandIn -OutputPath (Join-Path $script:Root 'artifacts\record') } | Should -Throw '*outside the repository*'
            $existing = Join-Path $outside 'out-existing'
            [void][IO.Directory]::CreateDirectory($existing)
            { & $script:Suites -PackageRoot $script:PackageStandIn -OutputPath $existing } | Should -Throw '*never overwritten*'
            { & $script:Suites -PackageRoot $script:PackageStandIn -OutputPath (Join-Path $outside 'out2') -SealedRelease -DevelopmentMode } | Should -Throw '*exclude each other*'
            Test-Path -LiteralPath (Join-Path $outside 'out2') | Should -BeFalse
        }
        finally { Remove-Item -LiteralPath $outside -Recurse -Force -ErrorAction Ignore }
    }

    It 'names every on-demand suite of the CI profile in its procedure' {
        $text = [IO.File]::ReadAllText($script:Suites)
        foreach ($name in 'Serve.Package', 'Storage.Package', 'Sealed-package.launcher', 'Serve.Page.Tests.ps1', 'EXL_RELEASE_PACKAGE') { $text | Should -Match ([regex]::Escape($name)) }
    }
}

Describe 'Written process records' {
    It 'keeps the severity bar and the release checks public, short and free of timelines, lab names and private paths' {
        foreach ($name in 'severity-bar.md', 'release-checks.md') {
            $path = Join-Path $script:Root ('.github\security\' + $name)
            $text = [IO.File]::ReadAllText($path)
            $text.Length | Should -BeLessThan 6000 -Because $name
            $text | Should -Not -Match '(?i)within \d+|\d+\s+(business\s+)?(hours?|days?|weeks?|months?)\b|\b20\d\d-\d\d-\d\d\b' -Because $name
            $text | Should -Not -Match '(?i)onmicrosoft\.com|\.corp\.|\.local\b|\\\\[A-Za-z0-9_-]+\\|Security-Assessments|Microsoft Scout|runbook' -Because $name
        }
        $bar = [IO.File]::ReadAllText((Join-Path $script:Root '.github\security\severity-bar.md'))
        foreach ($tool in 'CodeQL', 'PSScriptAnalyzer', 'NetAnalyzers') { $bar | Should -Match $tool }
        foreach ($outcome in 'Fixed', 'False positive', 'Not reachable', 'Accepted risk') { $bar | Should -Match ([regex]::Escape($outcome)) }
    }
}
