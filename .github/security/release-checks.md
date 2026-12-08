# Checks run for each release

Process description only; results are kept privately by the maintainer. Run on the release source, outside the repository tree.

## Signing a release

A release carries twelve signatures, each by the owner certificate and each with a trusted timestamp, in this order:

1. `Invoke-ExchangeLogReport.ps1`, `Database-Storage.ps1`, `ExchangeLogReport.psm1`, `ExchangeLogReport.psd1`, `src\Test-PackageIntegrity.ps1`, `src\Get-ExlExchangeSettings.ps1`, `Start-Setup.ps1`, `src\Setup.Config.ps1`, `src\Setup.Model.ps1` and `src\Setup.Gui.ps1` in `package\` (ten signatures, before the build; the build refuses unsigned files).
2. `.\tools\Build-Standalone.ps1` builds the folder. The PowerShell that it has just extracted from the pinned archive builds `engine\ExchangeLogReport.Engine.dll` and its record `engine\ExchangeLogReport.Engine.json` from the sources of the folder, and prints `SHA-256 before signing`. Keep that line.
3. `engine\ExchangeLogReport.Engine.dll`, in the built folder, by the step that hashes the file first:

   ```powershell
   .\tools\Build-Standalone.ps1 -SignEngine <built folder> -EngineSha256 <the value printed by the build> -Certificate (Get-Item 'Cert:\CurrentUser\My\0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6')
   ```

   The step hashes the file in front of it and stops, with the key untouched, unless the value is the one the build printed, the file is the assembly of its record and the sources of the record are the sources of the folder. It is the first use of the key for this file; the key asks for the owner as it does for the scripts. It prints the SHA-256 of the signed file and the one before signing.

   `-TimestampServer` only works with a server of the legacy Authenticode protocol; with an RFC 3161 server, sign without it and add the RFC 3161 timestamp to the signature before step 4, as for the scripts.
4. `.\tools\Build-Standalone.ps1 -Manifest <built folder>` requires the signature and the timestamp on the assembly, takes the signature off a copy, compares it with the record, requires the sources, the libraries, the compiler and the reference assemblies of the record to be those of the folder, and writes the unsigned manifest.
5. `PackageIntegrity.psd1`, the manifest, copied to `package\` once signed.
6. `.\tools\Build-Standalone.ps1 -Seal <built folder>` verifies the folder as a distribution, writes the ZIP and both SBOMs.

A signed assembly cannot be produced again byte for byte: keep the signed file and the printed line with the release evidence until the ZIP is published.

## The engine library before and after publication

Before the tag, on the release pull request:

- The CI step that builds the unsigned package builds the engine library twice, from two folders, and requires the same bytes. It must say `Matches the committed manifest`: the record it wrote is the one the signed manifest lists. `NotApplicable` on a release commit means the manifest does not describe these sources: stop.
- `.\tools\Build-Standalone.ps1 -Manifest <built folder>` requires `powershell\pwsh.runtimeconfig.json` to be the file of the pinned archive plus the properties that `product.json` declares, and nothing else. A change of those properties is measured first on a test computer: the portal, the Detailed and Usage reports and the hourly task, started by the launchers and directly.

After publication the attestation workflow runs `compare` (the ZIP against the tag and the pins, no code of the tag; it prints `engine_digest`), `rebuild` (the library rebuilt from the tag with the pinned PowerShell; the only job that runs code of the tag) and `attest` (needs both, and equal digests). If one fails again after a rerun, the release is suspect: do not announce it and publish a corrected version. Keep the `SHA-256 before signing` line, the CI run and the `engine_digest` with the release evidence.

## On-demand suites

CI does not run the suites that need a built package, a sealed package or a browser:

```powershell
.\.github\scripts\Invoke-OnDemandSuites.ps1 -PackageRoot <package folder> -OutputPath <new folder outside the repository> [-SealedRelease | -DevelopmentMode] [-SkipBrowser]
```

- `Serve.Package` and `Storage.Package` start the built package as a customer would, on synthetic data.
- The sealed-package launcher test runs with `-SealedRelease`, on the folder produced by `tools\Build-Standalone.ps1 -Seal`.
- The browser suites (`Serve.Page`, `Page.*`) need Microsoft Edge.
- The script writes `record.json` (version, commit, manifest hash, one entry per suite with its counts or the reason it did not run) and one log per suite. A suite that ran and failed makes the script throw after the record is written.

## Two seals of the same commit

The signed ZIP cannot be byte-identical between two seals: each signature carries its own timestamp. What can be checked is that nothing else differs:

```powershell
.\.github\scripts\Compare-ReleaseZips.ps1 -ReferenceZip <first.zip> -DifferenceZip <second.zip> -OutputPath <new record.json> -FailOnDifference
```

`EquivalentPayload` means every entry is identical, or differs only inside its Authenticode signature block, and the set of entries is the same. `Different` names the entries that differ elsewhere.

## SBOM

`tools\New-Sbom.ps1` writes `<zip name>.spdx.json` (SPDX 2.3) and `<zip name>.cdx.json` (CycloneDX 1.6) from one component list. Both are attached to the release; the attestation workflow verifies each against the ZIP bytes and attests it as its own subject. The CycloneDX schema used by the tests is kept under `.github\security\cyclonedx-1.6` (see `SOURCE.txt` there).
