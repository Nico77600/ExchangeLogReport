#!/usr/bin/env python3
"""Compares a release ZIP with the tagged source and the pinned third-party binaries.

Every file of the ZIP must be accounted for, and nothing else may be in it:
  * a file that comes from the repository equals the file at the tag (see below for line endings);
  * the signed PowerShell files and PackageIntegrity.psd1 equal the file at the tag up to the Authenticode signature
    block, and the block is the only difference;
  * powershell/ equals the pinned PowerShell archive of product.json, without its .pdb files, except for one file: pwsh.runtimeconfig.json is the file of the
    archive with the runtime properties that product.json declares (powerShell.runtimeConfiguration) inserted, and nothing else;
  * sqlite-tools/sqlite3.exe and the files of lib/sqlite equal the SHA-256 pins of product.json;
  * engine/ExchangeLogReport.Engine.dll is signed, and equals its build record once its Authenticode data is removed (the certificate table is cut off the end of the
    file, its entry and the check sum field are zeroed); engine/ExchangeLogReport.Engine.json describes the tagged sources (every tracked package/src/Engine.*.cs and
    Storage.*.cs, in ordinal order, with the SHA-256 of the file at the tag), the pinned compiler and reference assemblies of the archive, the pinned SQLite
    references and the options of the recipe that this script holds. The report carries engine_digest: the SHA-256 of the unsigned image and of the record, which the
    rebuild of the workflow must reproduce from the tag.
No source file is executed and nothing is built. The only download is the pinned PowerShell archive, checked against its SHA-256.

Line endings: the package builder copies the working tree of the owner's machine, where core.autocrlf turns the lone LF of
a text blob into CRLF. A file is therefore accepted when it equals the blob, or the blob with every lone LF turned into CRLF.
Files marked -text in .gitattributes and files that contain a NUL byte must equal the blob byte for byte.

Usage: compare_release_source.py --zip ZIP --source CHECKED_OUT_TAG [--tag vX.Y.Z] [--powershell-archive ARCHIVE] [--output REPORT.json]
Exit status 0 only when the ZIP is exactly the tagged source plus the pinned binaries.
"""
import argparse
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

SIGNED_SCRIPTS = (
    "Invoke-ExchangeLogReport.ps1", "Database-Storage.ps1", "ExchangeLogReport.psm1", "ExchangeLogReport.psd1",
    "src/Test-PackageIntegrity.ps1", "src/Get-ExlExchangeSettings.ps1",
    "Start-Setup.ps1", "src/Setup.Config.ps1", "src/Setup.Model.ps1", "src/Setup.Gui.ps1",
)
SIGNED_FILES = SIGNED_SCRIPTS + ("PackageIntegrity.psd1",)
SIGNATURE_BEGIN = b"# SIG # Begin signature block"
SIGNATURE_END = b"# SIG # End signature block"
# Mirrors tools/Build-Standalone.ps1: what the builder leaves out of package\ and what it adds from outside it.
BUILDER_EXCLUDED_TOP_FOLDERS = ("bin", "data", "logs", "reports", "host", "powershell", "sqlite-tools")
BUILDER_ROOT_FILES = ("product.json", "LICENSE", "SECURITY.md", "CHANGELOG.md")
BUILDER_SQLITE_TOOLS_FILES = {"sqlite-tools/NOTICE.txt": "lib/sqlite-tools/NOTICE.txt"}
BUILDER_SQLITE_TOOLS_EXECUTABLE = "sqlite-tools/sqlite3.exe"
LIMIT_BYTES = 2 * 1024 * 1024 * 1024
ENGINE_LIBRARY = "engine/ExchangeLogReport.Engine.dll"
ENGINE_RECORD = "engine/ExchangeLogReport.Engine.json"
# The recipe of the engine library as this script holds it, independently of the tagged module that builds it (tools/Build-Engine.ps1 takes the same values from
# package/ExchangeLogReport.psm1, Get-ExlEngineRecipe). A record that states other options, or the references of another recipe, is refused; a test keeps the two in step.
ENGINE_ASSEMBLY_NAME = "ExchangeLogReport.Engine"
ENGINE_SOURCE_PATTERNS = ("Engine.*.cs", "Storage.*.cs")
ENGINE_OPTIONS = {
    "optimization": "Release", "languageVersion": 14, "documentationMode": "None", "outputKind": "DynamicallyLinkedLibrary", "platform": "AnyCpu",
    "deterministic": True, "allowUnsafe": False, "checkOverflow": False, "nullableContextOptions": "Disable", "preprocessorSymbols": [],
    "debugInformation": "None", "encoding": "UTF-8", "treePathPrefix": "src/",
}
ENGINE_REFERENCE_NAMES = (
    "System.IO.Compression", "System.Text.Json", "System.Text.Encodings.Web", "System.Data.Common", "System.Linq", "System.Collections", "System.Text.RegularExpressions",
    "System.Runtime", "System.Memory", "System.ComponentModel.Primitives", "System.ComponentModel", "System.Transactions.Local", "System.Text.Encoding.Extensions",
    "System.Runtime.Extensions", "System.IO", "System.Runtime.InteropServices", "System.Console", "System.Collections.NonGeneric", "System.Diagnostics.Process",
    "System.Linq.Expressions", "System.Collections.Concurrent", "System.Threading", "System.Threading.Thread", "System.Threading.Tasks.Parallel", "System.IO.FileSystem",
    "System.IO.FileSystem.DriveInfo", "System.Net.Primitives", "System.Net.Security", "System.Net.Sockets", "System.Net.NetworkInformation", "System.Security.Cryptography",
    "System.Security.Cryptography.X509Certificates", "Microsoft.Win32.Primitives", "System.IO.Compression.ZipFile", "System.Net.HttpListener", "System.Net.WebHeaderCollection",
    "System.Threading.Tasks", "System.Security.AccessControl", "System.Security.Claims", "System.IO.FileSystem.AccessControl", "System.Security.Principal.Windows",
    "System.Security.Principal", "System.ObjectModel", "System.Collections.Specialized", "System.IO.Pipelines", "netstandard",
)
ENGINE_SQLITE_REFERENCES = ("Microsoft.Data.Sqlite", "SQLitePCLRaw.core")
ENGINE_COMPILER_FILES = ("Microsoft.CodeAnalysis.dll", "Microsoft.CodeAnalysis.CSharp.dll")
# The one edit that the package builder makes to a file of the PowerShell archive (tools/RuntimeConfiguration.ps1): the declaration is in product.json.
RUNTIME_CONFIGURATION_FILE = "pwsh.runtimeconfig.json"
RUNTIME_CONFIGURATION_ANCHOR = '"configProperties": {'
PROPERTY_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_.]{0,127}")
SHA256_UPPER = re.compile(r"[0-9A-F]{64}")
ENGINE_LIMIT_BYTES = 64 * 1024 * 1024
# Files the builder creates itself and that exist nowhere else: the engine library and its build record (the SBOM is a separate release asset).
BUILDER_GENERATED_FILES = (ENGINE_LIBRARY, ENGINE_RECORD)


class Mismatch(Exception):
    pass


def sha256_stream(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
    return digest.hexdigest()


def sha256_file(path):
    with open(path, "rb") as stream:
        return sha256_stream(stream)


def zip_path(value):
    if not isinstance(value, str) or not value or "\x00" in value:
        raise Mismatch("Invalid ZIP path")
    value = value.replace("\\", "/")
    if value.startswith("/") or ":" in value or any(part in ("", ".", "..") for part in value.split("/")):
        raise Mismatch(f"Unsafe ZIP path: {value}")
    return value


def read_zip_files(archive):
    files = {}
    seen = set()
    total = 0
    for entry in archive.infolist():
        name = zip_path(entry.filename.rstrip("/") if entry.is_dir() else entry.filename)
        if name.casefold() in seen:
            raise Mismatch(f"Duplicate or case-colliding ZIP entry: {name}")
        seen.add(name.casefold())
        if entry.flag_bits & 1 or stat.S_ISLNK(entry.external_attr >> 16):
            raise Mismatch("Encrypted ZIP entries and symlinks are not supported")
        if entry.is_dir():
            continue
        total += entry.file_size
        if total > LIMIT_BYTES:
            raise Mismatch("ZIP uncompressed size exceeds the reviewed limit")
        files[name] = entry
    if not files:
        raise Mismatch("The ZIP is empty")
    roots = {name.split("/")[0] for name in files}
    if len(roots) != 1 or any("/" not in name for name in files):
        raise Mismatch("The ZIP must hold exactly one package folder")
    prefix = roots.pop() + "/"
    return prefix, {name[len(prefix):]: entry for name, entry in files.items()}


def git(source, *arguments, data=None):
    result = subprocess.run(["git", "-C", str(source), *arguments], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode != 0:
        raise Mismatch(f"git {arguments[0]} failed: {result.stderr.decode('utf-8', 'replace').strip()}")
    return result.stdout


def tracked_files(source):
    return sorted(name for name in git(source, "ls-files", "-z").decode("utf-8").split("\x00") if name)


def unset_text_files(source, names):
    flagged = set()
    if not names:
        return flagged
    output = git(source, "check-attr", "-z", "--stdin", "text", data="\x00".join(names).encode("utf-8") + b"\x00")
    parts = output.decode("utf-8").split("\x00")
    for index in range(0, len(parts) - 2, 3):
        if parts[index + 2] == "unset":
            flagged.add(parts[index])
    return flagged


def package_relative(name):
    """The package-relative path of a tracked package/ file, or None when the builder leaves it out."""
    if not name.startswith("package/"):
        return None
    relative = name[len("package/"):]
    if relative.split("/")[0] in BUILDER_EXCLUDED_TOP_FOLDERS:
        return None
    if relative.startswith("docs/") and relative.endswith(".md"):
        return None
    if relative.startswith("docs/images/"):
        return None
    file_name = relative.rsplit("/", 1)[-1]
    if file_name.lower().endswith(".paths.psd1") or file_name.lower().endswith(".credential"):
        return None
    return relative


def lone_lf_to_crlf(data):
    return re.sub(rb"(?<!\r)\n", b"\r\n", data)


def split_signature(data):
    index = data.find(SIGNATURE_BEGIN)
    if index < 0:
        return data, None
    return data[:index], data[index:]


def signature_block_problem(block):
    """None when the block is exactly an Authenticode signature block: the begin line, base64 comment lines, the end line, nothing after."""
    lines = block.replace(b"\r\n", b"\n").split(b"\n")
    if lines[0] != SIGNATURE_BEGIN:
        return "the signature block does not start on its own line"
    try:
        end = lines.index(SIGNATURE_END)
    except ValueError:
        return "the signature block is not terminated"
    for line in lines[1:end]:
        if not re.fullmatch(rb"# [A-Za-z0-9+/=]+", line):
            return "the signature block holds a line that is not signature data"
    if any(line.strip() for line in lines[end + 1:]):
        return "there is text after the signature block"
    return None


def compare_signed(zip_bytes, source_bytes):
    zip_body, zip_block = split_signature(zip_bytes)
    source_body, source_block = split_signature(source_bytes)
    if zip_block is None:
        return "the ZIP file carries no Authenticode signature block"
    if zip_body and not zip_body.endswith(b"\n"):
        return "the signature block does not start on its own line"
    problem = signature_block_problem(zip_block)
    if problem:
        return f"{problem} in the ZIP file"
    if zip_body.rstrip(b"\r\n") != source_body.rstrip(b"\r\n"):
        return "the content before the signature block differs from the tag"
    if source_block is not None:
        problem = signature_block_problem(source_block)
        if problem:
            return f"{problem} at the tag"
    return None


def runtime_configuration_declaration(product):
    """The declared edit of pwsh.runtimeconfig.json (product.json, powerShell.runtimeConfiguration), or None; any other shape is refused."""
    declaration = product["powerShell"].get("runtimeConfiguration")
    if declaration is None:
        return None

    def invalid(why):
        raise Mismatch(f"product.json powerShell.runtimeConfiguration is not valid: {why}")

    if not isinstance(declaration, dict) or set(declaration) != {"file", "anchor", "properties"}:
        invalid("it must hold file, anchor and properties and nothing else")
    if declaration["file"] != RUNTIME_CONFIGURATION_FILE:
        invalid(f"file must be {RUNTIME_CONFIGURATION_FILE}")
    if declaration["anchor"] != RUNTIME_CONFIGURATION_ANCHOR:
        invalid("anchor must be the line that opens configProperties")
    properties = declaration["properties"]
    if not isinstance(properties, list) or not properties:
        invalid("properties is empty")
    names = set()
    for item in properties:
        if not isinstance(item, dict) or set(item) != {"name", "value"}:
            invalid("a property must hold name and value and nothing else")
        name, value = item["name"], item["value"]
        if not isinstance(name, str) or not PROPERTY_NAME.fullmatch(name):
            invalid("a property name is not valid")
        if not isinstance(value, bool) and not (isinstance(value, int) and 0 <= value <= 9007199254740991):
            invalid(f"the value of {name} must be true, false or a whole number")
        if name in names:
            invalid(f"{name} is declared twice")
        names.add(name)
    return declaration


def edit_runtime_configuration(data, declaration):
    """The runtime configuration with the declared properties inserted, one line each, right after the line that opens configProperties.

    Mirrors Get-RuntimeConfigurationWithProperties of tools/RuntimeConfiguration.ps1 (the two share tests/support/RuntimeConfigurationVectors.json): the anchor must be found
    exactly once, as a whole line; the file must be UTF-8 without a byte order mark with one kind of line ending; a declared property must not be in the file already; and
    the result must be the original document plus exactly the declared properties."""

    def stop(why):
        raise Mismatch(f"The runtime configuration cannot be edited: {why}")

    if data.startswith(b"\xef\xbb\xbf"):
        stop("the file has a byte order mark")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        stop("the file is not UTF-8")
    crlf = text.count("\r\n")
    lf = len(re.findall(r"(?<!\r)\n", text))
    if re.search(r"\r(?!\n)", text):
        stop("the file has a lone carriage return")
    if crlf and lf:
        stop("the file mixes line endings")
    ending = "\r\n" if crlf else "\n"
    anchor = declaration["anchor"]
    lines = list(re.finditer(r"^(?P<indent>[ ]*)" + re.escape(anchor) + r"\r?$", text, re.M))
    if text.count(anchor) != 1 or len(lines) != 1:
        stop(f"the anchor {anchor} is not found exactly once, as a whole line")
    for item in declaration["properties"]:
        if '"' + item["name"] + '"' in text:
            stop(f"{item['name']} is already in the file")
    insert_at = lines[0].end() + 1
    if text[lines[0].end():insert_at] != "\n":
        stop("the anchor line is the last line of the file")
    indent = lines[0].group("indent") + "  "
    inserted = ""
    for item in declaration["properties"]:
        value = item["value"]
        shown = ("true" if value else "false") if isinstance(value, bool) else str(value)
        inserted += f'{indent}"{item["name"]}": {shown},{ending}'
    edited = text[:insert_at] + inserted + text[insert_at:]
    try:
        before = json.loads(text)
        after = json.loads(edited)
        expected = dict(before["runtimeOptions"]["configProperties"])
        for item in declaration["properties"]:
            expected[item["name"]] = item["value"]
        actual = after["runtimeOptions"]["configProperties"]
    except (ValueError, KeyError, TypeError):
        stop("the file or the result is not the JSON document of a runtime configuration")
    if set(actual) != set(expected) or any(type(actual[key]) is not type(expected[key]) or actual[key] != expected[key] for key in expected):
        stop("the result does not hold the original properties and the declared ones")
    return edited.encode("utf-8")


def strip_authenticode(image):
    """The bytes of a PE image without its Authenticode data, and whether it carried any: (bytes, signed).

    The certificate table is cut off the end of the file, its entry in the data directories and the check sum field are zeroed; that is what the image was before it was
    signed. An image that has no certificate table is returned as it is. A table that is not exactly one PKCS#7 entry, aligned on 8 bytes, at the very end of the file, or an
    image that is not a well-formed PE image, is refused. Mirrors Get-ExlImageWithoutSignature of package/ExchangeLogReport.psm1 (the two share tests/support/PeStripVectors.json)."""

    def bad(why):
        raise Mismatch(f"The engine library is not a well-formed image ({why})")

    def u16(at):
        return int.from_bytes(image[at:at + 2], "little")

    def u32(at):
        return int.from_bytes(image[at:at + 4], "little")

    size = len(image)
    if size < 512:
        bad("too short")
    pe = int.from_bytes(image[0x3C:0x40], "little", signed=True)
    if image[0:2] != b"MZ" or pe < 0x40 or pe + 24 + 112 + 40 > size:
        bad("no DOS header")
    if image[pe:pe + 4] != b"PE\x00\x00":
        bad("no PE signature")
    optional = pe + 24
    magic = u16(optional)
    if magic == 0x10B:
        directories = optional + 96
    elif magic == 0x20B:
        directories = optional + 112
    else:
        bad("unknown optional header")
    if u32(directories - 4) < 5:
        bad("no certificate directory entry")
    entry = directories + 4 * 8
    if entry + 8 > size:
        bad("truncated headers")
    table_offset, table_size = u32(entry), u32(entry + 4)
    if table_offset == 0 and table_size == 0:
        return image, False
    if table_size < 8 or table_offset % 8 != 0 or table_offset <= entry + 8 or table_offset + table_size != size:
        bad("the certificate table is not alone at the end of the file")
    entry_length, revision, kind = u32(table_offset), u16(table_offset + 4), u16(table_offset + 6)
    if kind != 2 or revision not in (0x0200, 0x0100) or entry_length < 8 or entry_length > table_size or ((entry_length + 7) & ~7) != table_size:
        bad("the certificate table is not one PKCS#7 entry")
    stripped = bytearray(image[:table_offset])
    stripped[entry:entry + 8] = bytes(8)
    stripped[optional + 64:optional + 68] = bytes(4)
    return bytes(stripped), True


def engine_digest(unsigned_sha256, record_sha256):
    """One hash for the engine of a release: the SHA-256 of the unsigned image and of the record, as lower case hex lines. The rebuild of the workflow computes the same."""
    return hashlib.sha256(f"{unsigned_sha256.lower()}\n{record_sha256.lower()}\n".encode("ascii")).hexdigest()


def load_powershell_members(product, archive_path):
    expected = product["powerShell"]["sha256"].lower()
    declaration = runtime_configuration_declaration(product)
    scratch = None
    try:
        if archive_path is None:
            request = urllib.request.Request(product["powerShell"]["url"], headers={"User-Agent": "release-source-comparison"})
            scratch = tempfile.mkdtemp(prefix="powershell-archive-")
            archive_path = os.path.join(scratch, "PowerShell.zip")
            with urllib.request.urlopen(request, timeout=300) as response, open(archive_path, "xb") as output:
                for chunk in iter(lambda: response.read(1024 * 1024), b""):
                    output.write(chunk)
        if sha256_file(archive_path) != expected:
            raise Mismatch("The PowerShell archive does not match its SHA-256 pin in product.json")
        members = {}
        with zipfile.ZipFile(archive_path) as archive:
            for entry in archive.infolist():
                if entry.is_dir():
                    continue
                name = zip_path(entry.filename)
                if name.lower().endswith(".pdb"):
                    continue
                with archive.open(entry) as stream:
                    if declaration is not None and name == declaration["file"]:
                        members["powershell/" + name] = hashlib.sha256(edit_runtime_configuration(stream.read(), declaration)).hexdigest()
                    else:
                        members["powershell/" + name] = sha256_stream(stream)
    finally:
        if scratch is not None:
            shutil.rmtree(scratch, ignore_errors=True)
    if "powershell/pwsh.exe" not in members:
        raise Mismatch("The PowerShell archive has no pwsh.exe")
    return members


def engine_sources_at_tag(source, names, unset_text):
    """The engine sources of the tag as the recipe takes them: every tracked package/src/Engine.*.cs and Storage.*.cs of the top level of src, with the SHA-256 of its bytes.
    A source must keep its bytes on every checkout (text unset in .gitattributes), or the bytes read here would not be the ones that were compiled."""
    found = {}
    for name in names:
        if not name.startswith("package/src/"):
            continue
        base = name[len("package/src/"):]
        if "/" in base or not any(fnmatch.fnmatchcase(base, pattern) for pattern in ENGINE_SOURCE_PATTERNS):
            continue
        if name not in unset_text:
            raise Mismatch(f"{name} is an engine source and must have text unset in .gitattributes, so that every checkout holds the bytes that were compiled")
        found[base] = hashlib.sha256((Path(source) / name).read_bytes()).hexdigest()
    return found


def engine_record_problems(record_bytes, unsigned_sha256, length, product, sources, pins, shipped):
    """What the build record says, against the tag and the pins: the problems found, and the record. Nothing is built; every statement is checked against data."""
    problems = []
    if record_bytes.startswith(b"\xef\xbb\xbf") or b"\r" in record_bytes or not record_bytes.endswith(b"\n"):
        problems.append("The engine build record must be UTF-8 without a byte order mark, with LF line endings")
    try:
        record = json.loads(record_bytes.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return ["The engine build record is not UTF-8 JSON"], None

    def shape(value, keys, label):
        if not isinstance(value, dict) or set(value) != set(keys):
            problems.append(f"The engine build record {label} does not have the expected fields")
            return False
        return True

    top = ("recordVersion", "assemblyName", "version", "unsignedSha256", "length", "moduleVersionId", "compiler", "runtime", "options", "sources", "references")
    if not shape(record, top, "document"):
        return problems, None
    if record["recordVersion"] != 1 or record["assemblyName"] != ENGINE_ASSEMBLY_NAME:
        problems.append("The engine build record is not a record of the engine assembly")
    if record["version"] != product["version"]:
        problems.append(f"The engine build record is for version {record['version']}, the tag is {product['version']}")
    if record["unsignedSha256"] != unsigned_sha256.upper() or record["length"] != length or type(record["length"]) is not int:
        problems.append("The engine library, without its signature, is not the image that its build record describes")
    if not isinstance(record["moduleVersionId"], str) or not re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", record["moduleVersionId"]):
        problems.append("The module version id of the engine build record is not a GUID")

    if shape(record["options"], ENGINE_OPTIONS, "options") and json.dumps(record["options"], sort_keys=True) != json.dumps(ENGINE_OPTIONS, sort_keys=True):
        problems.append("The options of the engine build record are not the options of the recipe")

    compiler = record["compiler"]
    if shape(compiler, ("name", "version", "files"), "compiler"):
        files = compiler["files"]
        if compiler["name"] != "Microsoft.CodeAnalysis.CSharp" or not isinstance(compiler["version"], str) or not isinstance(files, list):
            problems.append("The compiler of the engine build record is not the C# compiler of the PowerShell archive")
        else:
            named = [item.get("name") if isinstance(item, dict) else None for item in files]
            if named != list(ENGINE_COMPILER_FILES):
                problems.append("The engine build record does not name the two compiler files of the PowerShell archive")
            for item in files:
                if isinstance(item, dict) and set(item) == {"name", "sha256"} and item["name"] in ENGINE_COMPILER_FILES:
                    if shipped.get("powershell/" + item["name"]) != str(item["sha256"]).lower():
                        problems.append(f"The compiler file {item['name']} of the engine build record is not the file of the pinned PowerShell archive")
                else:
                    problems.append("A compiler file of the engine build record does not have the expected fields")

    runtime = record["runtime"]
    if shape(runtime, ("powerShellVersion", "powerShellArchiveSha256", "dotNetVersion", "dotNetMajor"), "runtime"):
        pinned = product["powerShell"]
        if runtime["powerShellVersion"] != pinned["version"] or runtime["powerShellArchiveSha256"] != pinned["sha256"].upper():
            problems.append("The engine build record does not name the PowerShell archive that product.json pins")
        major = str(pinned.get("dotNetRuntimeVersion", "")).split(".")[0]
        if not major.isdigit() or type(runtime["dotNetMajor"]) is not int or runtime["dotNetMajor"] != int(major) or not str(runtime["dotNetVersion"]).startswith(major + "."):
            problems.append("The .NET runtime of the engine build record is not the one product.json pins")

    recorded = record["sources"]
    if not isinstance(recorded, list) or any(not isinstance(item, dict) or set(item) != {"path", "sha256"} for item in recorded):
        problems.append("The sources of the engine build record do not have the expected fields")
    else:
        prefix = ENGINE_OPTIONS["treePathPrefix"]
        names = [str(item["path"])[len(prefix):] if str(item["path"]).startswith(prefix) else None for item in recorded]
        if None in names or names != sorted(names):
            problems.append("The sources of the engine build record are not in ordinal order under src/")
        elif set(names) != set(sources) or len(set(names)) != len(names):
            missing = sorted(set(sources) - set(names))
            extra = sorted(set(names) - set(sources))
            problems.append(f"The sources of the engine build record are not the engine sources of the tag (missing: {', '.join(missing) or 'none'}; not at the tag: {', '.join(extra) or 'none'})")
        else:
            for item, name in zip(recorded, names):
                if str(item["sha256"]).lower() != sources[name]:
                    problems.append(f"The source {name} of the engine build record is not the file at the tag")

    references = record["references"]
    expected_paths = ["powershell/ref/" + name + ".dll" for name in ENGINE_REFERENCE_NAMES] + ["lib/sqlite/" + name + ".dll" for name in ENGINE_SQLITE_REFERENCES]
    if not isinstance(references, list) or any(not isinstance(item, dict) or set(item) != {"path", "sha256"} for item in references):
        problems.append("The references of the engine build record do not have the expected fields")
    elif [item["path"] for item in references] != expected_paths:
        problems.append("The references of the engine build record are not the references of the recipe")
    else:
        for item in references:
            path = item["path"]
            wanted = pins.get(path) if path.startswith("lib/sqlite/") else shipped.get(path)
            if wanted is None or not isinstance(item["sha256"], str) or item["sha256"].lower() != wanted or not SHA256_UPPER.fullmatch(item["sha256"]):
                problems.append(f"The reference {path} of the engine build record is not the pinned file")
    return problems, record


def compare_engine(archive, files, product, sources, pins, shipped, problems):
    """The engine library and its record in the ZIP against the tag and the pins. Appends what is wrong to problems; returns what the rebuild must reproduce, or None."""
    entries = {name: files.get(name) for name in (ENGINE_LIBRARY, ENGINE_RECORD)}
    if any(entry is None for entry in entries.values()):
        return None
    for name, entry in entries.items():
        if entry.file_size > ENGINE_LIMIT_BYTES:
            problems.append(f"{name} is larger than the reviewed limit")
            return None
    image = archive.read(entries[ENGINE_LIBRARY])
    record_bytes = archive.read(entries[ENGINE_RECORD])
    try:
        stripped, signed = strip_authenticode(image)
    except Mismatch as error:
        problems.append(str(error))
        return None
    if not signed:
        problems.append("The engine library carries no Authenticode signature (no certificate table)")
        return None
    unsigned_sha256 = hashlib.sha256(stripped).hexdigest()
    found, record = engine_record_problems(record_bytes, unsigned_sha256, len(stripped), product, sources, pins, shipped)
    problems.extend(found)
    if found or record is None:
        return None
    record_sha256 = hashlib.sha256(record_bytes).hexdigest()
    return {
        "signed_sha256": hashlib.sha256(image).hexdigest(), "unsigned_sha256": unsigned_sha256, "record_sha256": record_sha256,
        "engine_digest": engine_digest(unsigned_sha256, record_sha256), "sources": len(sources),
    }


def compare(zip_file, source, tag=None, powershell_archive=None):
    problems = []
    notes = {"line_ending_conversions": [], "signature_only_differences": []}
    source = Path(source)
    if tag is not None:
        head = git(source, "rev-parse", "HEAD").decode().strip()
        tagged = git(source, "rev-parse", f"refs/tags/{tag}^{{commit}}").decode().strip()
        if head != tagged:
            raise Mismatch("The source folder is not the exact tag")
    if git(source, "status", "--porcelain", "--untracked-files=no").strip():
        raise Mismatch("The source folder has modifications against the tag")
    product = json.loads((source / "product.json").read_text(encoding="utf-8-sig"))
    if tag is not None and product.get("version") != tag[1:]:
        raise Mismatch("product.json at the tag does not carry the tag version")

    with zipfile.ZipFile(zip_file) as archive:
        prefix, files = read_zip_files(archive)
        repository = {}
        names = tracked_files(source)
        for name in names:
            relative = package_relative(name)
            if relative is not None:
                repository[relative] = name
        for name in BUILDER_ROOT_FILES:
            if name not in names:
                raise Mismatch(f"{name} is not tracked at the tag")
            repository[name] = name
        for packaged, tracked in BUILDER_SQLITE_TOOLS_FILES.items():
            if tracked not in names:
                raise Mismatch(f"{tracked} is not tracked at the tag")
            repository[packaged] = tracked
        if "PackageIntegrity.psd1" not in repository:
            raise Mismatch("The signed manifest package/PackageIntegrity.psd1 is not committed at the tag")
        for name in SIGNED_SCRIPTS:
            if name not in repository:
                raise Mismatch(f"The signed script {name} is not tracked at the tag")

        pins = {BUILDER_SQLITE_TOOLS_EXECUTABLE: product["sqliteTools"]["executableSha256"].lower()}
        for library in (product.get("sqliteLibraries") or {}).get("packages", []):
            for file in library["files"]:
                pins["lib/sqlite/" + file["path"]] = file["sha256"].lower()
        shipped = load_powershell_members(product, powershell_archive)
        unset_text = unset_text_files(source, sorted(set(repository.values())))
        engine_sources = engine_sources_at_tag(source, names, unset_text)

        expected = set(repository) | set(pins) | set(shipped) | set(BUILDER_GENERATED_FILES)
        for name in sorted(set(files) - expected):
            problems.append(f"In the ZIP but in neither the tag nor the pins: {name}")
        for name in sorted(expected - set(files)):
            problems.append(f"Expected from the tag or the pins but missing from the ZIP: {name}")
        engine = compare_engine(archive, files, product, engine_sources, pins, shipped, problems)

        for name in sorted(set(files) & expected):
            entry = files[name]
            if name in repository:
                blob = (source / repository[name]).read_bytes()
                with archive.open(entry) as stream:
                    packed = stream.read()
                if packed == blob:
                    pass
                elif name in SIGNED_FILES:
                    reason = compare_signed(packed, blob)
                    if reason is None:
                        notes["signature_only_differences"].append(name)
                    else:
                        problems.append(f"Signed file differs from the tag: {name}: {reason}")
                elif repository[name] not in unset_text and b"\x00" not in blob[:8000] and packed == lone_lf_to_crlf(blob):
                    notes["line_ending_conversions"].append(name)
                else:
                    problems.append(f"File differs from the tag: {name}")
            if name in pins or name in shipped:
                with archive.open(entry) as stream:
                    actual = sha256_stream(stream)
                wanted = pins.get(name) or shipped.get(name)
                if actual != wanted:
                    problems.append(f"Third-party binary differs from its pin: {name}")
    return {
        "zip": os.path.basename(str(zip_file)),
        "tag": tag,
        "files": len(files),
        "from_repository": len([n for n in files if n in repository]),
        "from_pins": len([n for n in files if n in pins]),
        "from_powershell_archive": len([n for n in files if n in shipped]),
        "line_ending_conversions": len(notes["line_ending_conversions"]),
        "signature_only_differences": sorted(notes["signature_only_differences"]),
        "engine": engine,
        "problems": problems,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--zip", required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--tag")
    parser.add_argument("--powershell-archive")
    parser.add_argument("--output")
    arguments = parser.parse_args(argv)
    try:
        report = compare(arguments.zip, arguments.source, arguments.tag, arguments.powershell_archive)
    except (Mismatch, zipfile.BadZipFile, OSError, KeyError, ValueError) as error:
        print(f"FAILED: {error}", file=sys.stderr)
        return 1
    if arguments.output:
        Path(arguments.output).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({key: value for key, value in report.items() if key != "problems"}))
    for problem in report["problems"][:50]:
        print(f"FAILED: {problem}", file=sys.stderr)
    if len(report["problems"]) > 50:
        print(f"FAILED: {len(report['problems']) - 50} more problem(s)", file=sys.stderr)
    return 1 if report["problems"] else 0


if __name__ == "__main__":
    sys.exit(main())
