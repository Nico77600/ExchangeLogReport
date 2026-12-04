# Third-party components

The folder `lib\sqlite` contains unmodified binaries from nuget.org. Each file is the file of the official package named below, at the exact version, and its SHA-256 is pinned in `product.json` and checked when the package is built. The package check (`PackageIntegrity.psd1`) hashes the same files at every start.

**Why the binaries are committed.** The repository keeps these seven third-party binaries so that a package can be built offline and reproduced from the repository alone, and so that the code analysis compiles the engine against the exact assemblies that ship, without a package restore. What replaces a review of the binaries is control of their origin: every file has its upstream package and its SHA-256 pinned in `product.json`, and the package builder (`tools\Test-SqliteLibraries.ps1`) stops when a file differs from its pin, at every phase of the build. The signed manifest then hashes the same files in the package.

## SQLite libraries (`lib\sqlite`)

| Component | Version | Upstream source | File in the package (file in the NuGet package) | SHA-256 of the file | License |
|---|---|---|---|---|---|
| Microsoft.Data.Sqlite.Core (Microsoft) | 11.0.0 | https://www.nuget.org/api/v2/package/Microsoft.Data.Sqlite.Core/11.0.0 | `Microsoft.Data.Sqlite.dll` (`lib/net10.0/Microsoft.Data.Sqlite.dll`) | `18088975944ebf82225e4584991736be68c2b941ec19a748d7dd65df89872a3b` | MIT: https://github.com/dotnet/efcore/blob/main/LICENSE.txt |
| SQLitePCLRaw.core (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.core/3.0.5 | `SQLitePCLRaw.core.dll` (`lib/netstandard2.0/SQLitePCLRaw.core.dll`) | `4eb1f407f1a8ef795853c95af73edfb9aa7777e8c11aafe04612691337ccea08` | Apache-2.0: https://github.com/ericsink/SQLitePCL.raw/blob/master/LICENSE.TXT |
| SQLitePCLRaw.provider.e_sqlite3 (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.provider.e_sqlite3/3.0.5 | `SQLitePCLRaw.provider.e_sqlite3.dll` (`lib/netstandard2.0/SQLitePCLRaw.provider.e_sqlite3.dll`) | `7cd7ef412249b59dd8a8483ddd5e1c33c5c5cf91e9a3937d986e8387be20415b` | Apache-2.0 |
| SQLitePCLRaw.config.e_sqlite3 (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.config.e_sqlite3/3.0.5 | `SQLitePCLRaw.batteries_v2.dll` (`lib/netstandard2.0/SQLitePCLRaw.batteries_v2.dll`) | `1ee3c6ff4d39171690d6ff6f84b4d876ed038ca28e39bb6e74995f52d2aacf8b` | Apache-2.0 |
| SQLite (the SQLite project; packaging copyright SourceGear), SQLite 3.54.1 | 3.54.1 | https://www.nuget.org/api/v2/package/SQLite/3.54.1 | `runtimes\win-x64\e_sqlite3.dll` (`runtimes/win-x64/native/e_sqlite3.dll`) | `922ab7ff7e47ef2694ca5f62adbefcc44c637bf5d082488c286816ed5d06363f` | Apache-2.0 (packaging); SQLite itself is in the public domain: https://sqlite.org/copyright.html |
| SQLite (the SQLite project; packaging copyright SourceGear), SQLite 3.54.1 | 3.54.1 | the same package | `runtimes\win-arm64\e_sqlite3.dll` (`runtimes/win-arm64/native/e_sqlite3.dll`) | `549b40e3b7cb088ae09a27ede1db9bfba465ca1ebb12573e0c7326de63ae47d3` | the same |

SHA-256 of the NuGet packages themselves (the `.nupkg` downloaded from the URL above):

| Package | SHA-256 of the `.nupkg` |
|---|---|
| Microsoft.Data.Sqlite.Core 11.0.0 | `4ce7240fcbb5dbeac2c2784aa39bf1dee334f89d684ec5d37de7aef3544b3dbe` |
| SQLitePCLRaw.core 3.0.5 | `7476b4b8e067d88c4cb598a31893b511037b88e05c28d524f4b4433fe9f69048` |
| SQLitePCLRaw.provider.e_sqlite3 3.0.5 | `10c6d3daac432bb382dda06c35e5f7ffcce3618792141bd91656527f06ef5b25` |
| SQLitePCLRaw.config.e_sqlite3 3.0.5 | `1c3908111a4a14e898839836bea9c4da390edc669b297c404de92422abee3ab1` |
| SQLite 3.54.1 | `a08ea100e02c7bc6a502905f0dc7630a6af8ce68df5c96d92032e9efb0ec5244` |

## PowerShell and the .NET runtime (`powershell`)

The folder `powershell` of a release package holds the portable PowerShell archive of Microsoft with the .NET runtime that it carries, byte for byte, except for one file. The archive, its SHA-256 and its version are pinned in `product.json` and checked when the package is built; `pwsh.exe` must carry a valid Microsoft Authenticode signature, and it is not changed. The archive brings its own `ThirdPartyNotices.txt`.

**The one edited file.** The package builder inserts three runtime properties into `powershell\pwsh.runtimeconfig.json`, right after the line that opens `configProperties`: `System.Runtime.TieredPGO` set to `false`, `System.GC.Gen0MaxBudget` set to `33554432` and `System.StartupHookProvider.IsSupported` set to `false`. They are declared in `product.json` (`powerShell.runtimeConfiguration`). The edit is anchored on that line: the build stops if the line is not found exactly once or if a property is already there. The comparison of a release with the pinned archive (`.github\scripts\compare_release_source.py`) makes the same insertion and requires the bytes of the release, so no other difference is accepted. The signed manifest lists the edited file like every other file of the folder.

**A compiler used as a build tool.** The C# compiler inside the archive (`Microsoft.CodeAnalysis.CSharp.dll`) builds the engine library of the package (`engine\ExchangeLogReport.Engine.dll`) from the C# sources at release time. It is a build tool and is not part of the library; a source tree compiles the same sources with it in memory.

| Component | Version | Upstream source | File | SHA-256 | License |
|---|---|---|---|---|---|
| PowerShell (Microsoft) | 7.7.0 | https://github.com/PowerShell/PowerShell/releases/download/v7.7.0/PowerShell-7.7.0-win-x64.zip | the archive, extracted to `powershell\` (one file edited, see above) | `7c74e03b20a75b59715847439d046a6214b1863ee79b187872980f139bb4a05f` (the SHA-256 printed in the release notes of v7.7.0) | MIT: https://github.com/PowerShell/PowerShell/blob/master/LICENSE.txt |
| .NET runtime (Microsoft), inside the PowerShell archive | 11.0.0 | the same archive | the runtime files of `powershell\` (`System.Private.CoreLib.dll` and the others) | the same archive | MIT: https://github.com/dotnet/runtime/blob/main/LICENSE.TXT |

## SQLite command-line tool (`sqlite-tools`)

| Component | Version | Upstream source | File | SHA-256 |
|---|---|---|---|---|
| SQLite command-line shell (Windows x64) | 3.54.1 | https://www.sqlite.org/2026/sqlite-tools-win-x64-3540100.zip | the archive | `fb20997ade5583a5fbf1e36db7bc3c82c9416b3f314f16961e1572aa4e49487d` (SHA3-256 published by sqlite.org: `e171f3993a992edf076746926dd52b5e2ebfabaee38818e74987e1d8112ab987`) |
| | | | `sqlite3.exe`, the only file taken from it | `3627c4ce2632949ee6d795c92e0a33f68fb30235f0a55a7719f0636414d8e1d3` |

SQLite is in the public domain: https://sqlite.org/copyright.html. The tool is used for the read-only measure of `Database-Storage.cmd`; see `sqlite-tools\NOTICE.txt`.
