# Third-party components

The folder `lib\sqlite` contains unmodified binaries from nuget.org. Each file is the file of the official package named below, at the exact version, and its SHA-256 is pinned in `product.json` and checked when the package is built. The package check (`PackageIntegrity.psd1`) hashes the same files at every start.

**Why the binaries are committed.** The repository keeps these seven third-party binaries so that a package can be built offline and reproduced from the repository alone, and so that the code analysis compiles the engine against the exact assemblies that ship, without a package restore. What replaces a review of the binaries is control of their origin: every file has its upstream package and its SHA-256 pinned in `product.json`, and the package builder (`tools\Test-SqliteLibraries.ps1`) stops when a file differs from its pin, at every phase of the build. The signed manifest then hashes the same files in the package.

## SQLite libraries (`lib\sqlite`)

| Component | Version | Upstream source | File in the package (file in the NuGet package) | SHA-256 of the file | License |
|---|---|---|---|---|---|
| Microsoft.Data.Sqlite.Core (Microsoft) | 11.0.1 | https://www.nuget.org/api/v2/package/Microsoft.Data.Sqlite.Core/11.0.1 | `Microsoft.Data.Sqlite.dll` (`lib/net10.0/Microsoft.Data.Sqlite.dll`) | `18cd89acaf99e13a66cc73423ce3cf941769f6e71360f761ce2b8ef552b47c6d` | MIT: https://github.com/dotnet/efcore/blob/main/LICENSE.txt |
| SQLitePCLRaw.core (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.core/3.0.5 | `SQLitePCLRaw.core.dll` (`lib/netstandard2.0/SQLitePCLRaw.core.dll`) | `4eb1f407f1a8ef795853c95af73edfb9aa7777e8c11aafe04612691337ccea08` | Apache-2.0: https://github.com/ericsink/SQLitePCL.raw/blob/master/LICENSE.TXT |
| SQLitePCLRaw.provider.e_sqlite3 (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.provider.e_sqlite3/3.0.5 | `SQLitePCLRaw.provider.e_sqlite3.dll` (`lib/netstandard2.0/SQLitePCLRaw.provider.e_sqlite3.dll`) | `7cd7ef412249b59dd8a8483ddd5e1c33c5c5cf91e9a3937d986e8387be20415b` | Apache-2.0 |
| SQLitePCLRaw.config.e_sqlite3 (Eric Sink) | 3.0.5 | https://www.nuget.org/api/v2/package/SQLitePCLRaw.config.e_sqlite3/3.0.5 | `SQLitePCLRaw.batteries_v2.dll` (`lib/netstandard2.0/SQLitePCLRaw.batteries_v2.dll`) | `1ee3c6ff4d39171690d6ff6f84b4d876ed038ca28e39bb6e74995f52d2aacf8b` | Apache-2.0 |
| SQLite (the SQLite project; packaging copyright SourceGear), SQLite 3.55.0 | 3.55.0 | https://www.nuget.org/api/v2/package/SQLite/3.55.0 | `runtimes\win-x64\e_sqlite3.dll` (`runtimes/win-x64/native/e_sqlite3.dll`) | `5b003f2bda18edbf84cec3c0a8deb2a1b3b7bd1a045937c77f6e698c8b705bb4` | Apache-2.0 (packaging); SQLite itself is in the public domain: https://sqlite.org/copyright.html |
| SQLite (the SQLite project; packaging copyright SourceGear), SQLite 3.55.0 | 3.55.0 | the same package | `runtimes\win-arm64\e_sqlite3.dll` (`runtimes/win-arm64/native/e_sqlite3.dll`) | `18d9d96c426b9c4a02636fe3b60798ba8cbed8e39e907aa63eec3d55be311907` | the same |

SHA-256 of the NuGet packages themselves (the `.nupkg` downloaded from the URL above):

| Package | SHA-256 of the `.nupkg` |
|---|---|
| Microsoft.Data.Sqlite.Core 11.0.1 | `4bfef7526e9dfbd6edca7a762e11de850127aebfee3ba39465694885328767c2` |
| SQLitePCLRaw.core 3.0.5 | `7476b4b8e067d88c4cb598a31893b511037b88e05c28d524f4b4433fe9f69048` |
| SQLitePCLRaw.provider.e_sqlite3 3.0.5 | `10c6d3daac432bb382dda06c35e5f7ffcce3618792141bd91656527f06ef5b25` |
| SQLitePCLRaw.config.e_sqlite3 3.0.5 | `1c3908111a4a14e898839836bea9c4da390edc669b297c404de92422abee3ab1` |
| SQLite 3.55.0 | `9642674f2a192e383ece726c47a3c104ab926b8034864c300ecdd2ccb201279d` |

## PowerShell and the .NET runtime (`powershell`)

The folder `powershell` of a release package holds the portable PowerShell archive of Microsoft with the .NET runtime that it carries, byte for byte, except for one file. The archive, its SHA-256 and its version are pinned in `product.json` and checked when the package is built; `pwsh.exe` must carry a valid Microsoft Authenticode signature, and it is not changed. The archive brings its own `ThirdPartyNotices.txt`.

**The one edited file.** The package builder inserts three runtime properties into `powershell\pwsh.runtimeconfig.json`, right after the line that opens `configProperties`: `System.Runtime.TieredPGO` set to `false`, `System.GC.Gen0MaxBudget` set to `33554432` and `System.StartupHookProvider.IsSupported` set to `false`. They are declared in `product.json` (`powerShell.runtimeConfiguration`). The edit is anchored on that line: the build stops if the line is not found exactly once or if a property is already there. The comparison of a release with the pinned archive (`.github\scripts\compare_release_source.py`) makes the same insertion and requires the bytes of the release, so no other difference is accepted. The signed manifest lists the edited file like every other file of the folder.

**A compiler used as a build tool.** The C# compiler inside the archive (`Microsoft.CodeAnalysis.CSharp.dll`) builds the engine library of the package (`engine\ExchangeLogReport.Engine.dll`) from the C# sources at release time. It is a build tool and is not part of the library; a source tree compiles the same sources with it in memory.

| Component | Version | Upstream source | File | SHA-256 | License |
|---|---|---|---|---|---|
| PowerShell (Microsoft) | 7.7.1 | https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip | the archive, extracted to `powershell\` (one file edited, see above) | `8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48` (the SHA-256 printed in the release notes of v7.7.1) | MIT: https://github.com/PowerShell/PowerShell/blob/master/LICENSE.txt |
| .NET runtime (Microsoft), inside the PowerShell archive | 11.0.1 | the same archive | the runtime files of `powershell\` (`System.Private.CoreLib.dll` and the others) | the same archive | MIT: https://github.com/dotnet/runtime/blob/main/LICENSE.TXT |

## SQLite command-line tool (`sqlite-tools`)

| Component | Version | Upstream source | File | SHA-256 |
|---|---|---|---|---|
| SQLite command-line shell (Windows x64) | 3.55.0 | https://www.sqlite.org/2026/sqlite-tools-win-x64-3550000.zip | the archive | `dc37d68b0009281e489531dbd76b078161e5d002a08056ec4f79e6e31542ebfe` (SHA3-256 published by sqlite.org: `44f171f4e6a60b71f07863c30047862cf0a0d0dc980e9db2c11bb14ed447d890`) |
| | | | `sqlite3.exe`, the only file taken from it | `12fcfacba589ec810d824688074c7b5065e0f117378fc5a50a3816a9dc158b18` |

SQLite is in the public domain: https://sqlite.org/copyright.html. The tool is used for the read-only measure of `Database-Storage.cmd`; see `sqlite-tools\NOTICE.txt`.
