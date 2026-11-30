# Checks run for each release

Process description only; results are kept privately by the maintainer. Run on the release source, outside the repository tree.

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
