# Public provenance declaration

- Repository: https://github.com/Nico77600/ExchangeLogReport
- Default branch: `main`
- Release: `v3.2.0` (`ExchangeLogReport-3.2.0-win-x64.zip`)
- Base of the release branch: public `main` at `502361d21a2c301eb1fba2547311027a3f373622` (merge of pull request #14, 2026-11-23, after tag `v3.1.0`)
- Audited revision: `4fd26d8a315973d6b7bdd9a3d73ed92c8caf5109` (merge of pull request #15, the commit tagged `v3.2.0`, which carries the release content of `release/3.2.0`; this provenance record is the next commit and changes no other file)
- Audit date: 2026-11-30
- Public commits inspected across branches and tags: 56 (52 before the release branch, on `main`, the 10 other public branches and the tags `v1.3.1`, `v1.4.0`, `v1.6.1`, `v2.0.0`, `v2.1.0`, `v2.1.1`, `v3.0.0`, `v3.0.1` and `v3.1.0`, plus the 3 commits of the release, the 2 of its branch and the merge of pull request #15, plus the 1 commit of the Dependabot branch of the open pull request #13, which is not merged)
- `Co-authored-by: Copilot` findings: none (no `Co-authored-by` trailer at all in the 56 commits)
- Previous audit: `83021c0abf853d55707089773dd9e6a152efb2e1`, 2026-11-17, 45 public commits, no `Co-authored-by: Copilot` finding

This declaration records the public commit-history audit at the revision above. It was written after the release and added to `main` only: the tag `v3.2.0` carries the previous declaration. It is not a cryptographic signature and does not make claims about how source code was authored. Release assets are covered by the GitHub Actions workflow in `.github/workflows/attest-release.yml`; run it manually for an existing release when needed.

## Package integrity

The release ZIP (`ExchangeLogReport-3.2.0-win-x64.zip`, built by `tools/Build-Standalone.ps1`) is the user deliverable; the source archives of a release are not.

- The six PowerShell files that run first (`Invoke-ExchangeLogReport.ps1`, `Database-Storage.ps1`, `ExchangeLogReport.psm1`, `ExchangeLogReport.psd1`, `src/Test-PackageIntegrity.ps1`, `src/Get-ExlExchangeSettings.ps1`) and the manifest `PackageIntegrity.psd1` carry the owner's Authenticode signature with a trusted timestamp. The verifier hard-codes the signer thumbprint (`0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6`).
- The manifest lists the SHA-256 of every other protected file in two groups: `Files` (present in the repository and in the package: the C# sources compiled in memory, the SQLite libraries, the report template, the HTML guides, the launchers, the README and notices) and `DistributionFiles` (built binaries that exist in the package only: the PowerShell runtime `powershell/` and the SQLite tool `sqlite-tools/`). These are hash-protected by the signed manifest, not signed by the owner. The launchers (`.cmd`) cannot carry an Authenticode signature: the manifest protects them by hash.
- The launchers and the entry scripts run the verifier before any other code of the package; a file that is missing, changed, unknown or a reparse point stops the start. The configuration, the generated folders and the mail credential are the only unprotected places.
- The builder works in three steps so that the owner signs between them: build the folder (it refuses unsigned scripts), write the unsigned manifest, then seal the package once the signed manifest is in the repository. No key material is read by any tool of the repository.
- Continuous integration builds an unsigned package from the signed sources and verifies it with `-DevelopmentMode` (files and signatures; the built folders are assembled on the runner and are not compared with the manifest).

Two builds of the 3.2.0 package, made with the same pinned binaries, gave ZIP files whose 750 file entries are identical; only the timestamps of the 7 directory entries differ. `.github/scripts/Compare-ReleaseZips.ps1` compares two ZIPs entry by entry.

## Attesting the release

`.github/workflows/attest-release.yml` runs in two jobs when a release is published, or by hand for an existing release tag. A read-only job with no secret checks out the tag as data and runs `.github/scripts/compare_release_source.py`: the ZIP must be the tagged source plus the pinned binaries and nothing else. The attesting job then downloads the published ZIP, checks the inventory of the signed manifest against its bytes (without running any of it), checks that the signature blocks are present and that the report page template and its script are complete, requires the ZIP bytes and the tagged commit to be the ones the first job compared, and attests the ZIP bytes. It also attests the two SBOM files of the release (`<zip name>.spdx.json`, SPDX 2.3, and `<zip name>.cdx.json`, CycloneDX 1.6) after checking that each describes the ZIP bytes and the version of the release and that both list the same components. Authenticode signatures are validated on Windows, at launch, by the verifier.
