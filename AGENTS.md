# Development and publication

## Development

- Preserve existing test, packaging, installation, and local deployment procedures.
- Run the project's existing validation commands before promoting a change.
- Keep private configuration, credentials, customer data, and backup files out of commits and release packages.
- Commits carry only the repository owner's identity. Do not add co-author trailers for assistants or tools.
- Preview public changes and obtain the repository owner's approval before publishing.

## Changes to main

1. Fetch public main and prepare a short-lived branch from the current public history.
2. Include only the intended changes; do not import private development history.
3. Push the branch, open a pull request targeting main, and review the diff and available checks.
4. Merge the pull request. The initial solo-maintainer baseline requires no second-person approval.
5. Refresh the public clone after merging without discarding unrelated local changes.

Direct pushes, force pushes, and deletion of public main are prohibited. Do not bypass or weaken repository rules. New required CI checks and Git commit-signing requirements must be established and approved before they become blocking.

## Releases

1. Use a new version and create its v-prefixed tag on the intended commit already merged into public main.
2. Never move, delete, or reuse an existing version tag.
3. Use the existing packaging procedure on the reviewed release source. Complete any configured signing before packaging: the ten PowerShell files are signed before the build, the engine library after it (`tools/Build-Standalone.ps1 -SignEngine`), and the manifest last (`-Manifest`, then `-Seal`), twelve signatures in all. The engine library is built by the PowerShell that `product.json` pins, never committed, and never rebuilt by hand to "fix" a hash: a release whose rebuild differs is not published.
4. Create a draft release and upload all intended assets before publication. Check the tag, commit, version, asset inventory, and hashes.
5. Publish the complete draft. Published assets are immutable; a correction requires a new version.
6. If configured, confirm the attestation workflow succeeds for the distributed files. A source-only fallback does not attest a missing release ZIP.
7. After publishing, add this notice at the top of the release notes of the version it replaces (the release body stays editable; its tag and assets do not change):

   ```markdown
   > [!WARNING]
   > **This is not the latest version.** Download the current one from the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest).
   ```

## Security and recovery

Keep secret scanning and push protection enabled. Do not routinely bypass alerts. Dependency scanning is not a replacement for the project's tests and analysis. Follow SECURITY.md for sensitive reports. Maintain versioned backups of public Git history, release assets, and settings outside the repository; keep an additional copy off the development machine.

For a new public repository, configure these branch/tag protections and future-release immutability before the first release. Enable dependency graph, Dependabot alerts, secret scanning, push protection, and private vulnerability reporting. Personal-account repositories do not automatically inherit these settings. Automatic merges are not part of this baseline. Dependabot is limited to update pull requests for GitHub Actions; NuGet is covered by alerts only, from the dependency graph and the scheduled vulnerability watch.

## CI and provenance

GitHub Actions runs the existing tests and package builder on a disposable Windows runner using the project's configured PowerShell edition. It does not connect to the development lab or use publication credentials. The unsigned build also builds the engine library twice, from two folders, and requires the same bytes; when the committed signed manifest lists exactly these engine sources, the record it wrote must be the record that manifest lists, so a library built by another host is caught on the release pull request, before the tag exists. CI helpers live under .github/scripts and are not part of the runtime package.

PowerShell syntax and analyzer execution must succeed. PSScriptAnalyzer diagnostics and CodeQL findings are initially advisory, not automatically fixed. CodeQL analyzes workflows and, where configured, C# sources; it does not analyze PowerShell. An unsuccessful scan is not evidence of security or complete coverage.

Required validation checks are enabled only after successful GitHub runs. Do not bypass them or weaken existing tests to publish. If a check fails, inspect its evidence and address the cause.

The release attestation workflow has three jobs. The attest job, which holds the signing and attestation rights, does not build or execute repository code: it downloads the published ZIPs, verifies their signed inventory, requires the ZIP bytes, the tagged commit and the engine library to be the ones the other two jobs compared and rebuilt, and attests the actual published ZIP bytes; it does not prove their original build. A separate read-only job with no secret and no right beyond `contents: read` checks out the tag as data and the workflow's own commit, and runs `.github/scripts/compare_release_source.py` to confirm that the ZIP is the tagged source plus the pinned binaries and nothing else. That script reads and executes nothing of the tag. It also takes the engine library apart: it removes its Authenticode data (the same strict cut as the module: one PKCS#7 entry, alone at the end of the file) and requires the rest to be the image that the signed build record describes, and requires the record to name exactly the tagged engine sources, the pinned compiler and reference assemblies of the PowerShell archive, the pinned SQLite references and the options of the recipe. The `powershell/` folder of the ZIP must be the pinned archive, with one allowed difference: `pwsh.runtimeconfig.json` is the archive's file with the runtime properties that `product.json` declares (`powerShell.runtimeConfiguration`) inserted, and the script makes the same insertion and requires the bytes. The third job, `rebuild`, runs on Windows with `contents: read`, no secret, no identity token and no attestation right: it downloads the PowerShell archive that the tag pins, checks its SHA-256, and runs `tools/Build-Engine.ps1` of the workflow's own commit with that PowerShell on the tagged sources. That tool takes the recipe from the module of the tagged package, so it runs code of the tag. This is the only place where code of the tag runs in the workflow, and it is never a job that holds a token that can sign or attest: the tool runs in a child process with an empty environment and a time limit, and the job's own step hashes the two files it wrote and writes one output, the SHA-256 of the unsigned image and of the record (one hash, computed the same way by the comparison script). The attest job needs both jobs and requires the two digests to be equal. A tag whose recipe lied could make the rebuild print any digest; what stops a different library is the comparison, which needs no code of the tag, so the rebuild proves that the tagged sources and the tagged recipe produce the shipped library, and does not make a malicious repository honest. If any job fails after publication, the release is published but not attested, and the run summary says so: for a transient GitHub error re-run the workflow, or run it manually from the default branch with the exact tag; if the comparison or the rebuild names a difference between the ZIP and the tag, treat the release as suspect, do not announce it, investigate, and publish a corrected version (published assets cannot change). Manual attestation must run from the default branch with an explicit existing release tag. Missing releases or ZIPs fail explicitly; no source archive is substituted. The workflow attests releases that carry the engine library (3.3.0 and later): an older release has none and is not attested again by it.

Actions are pinned to full commit IDs. Updates require review of the action source and an explicit pin change. Repository policies may reject unpinned or unapproved actions; never relax them to merge a contribution.

The advisory C# job uses manual compilation through `.github\scripts\Build-CodeQLProduction.ps1` and `.github\codeql\Production.proj`. It compiles every production `package\src\*.cs` recursively against the running PowerShell framework references and the exact shipped SQLite assemblies, without NuGet restore or executing/loading the tool. Outputs stay outside the runtime package; do not distribute them. The build manifest checks source/reference inventories, but only the hosted CodeQL tracer/database diagnostics can establish complete extraction. CodeQL does not analyze PowerShell.

## Documentation and visual publication review

Preserve the approved public/runtime README presentation, author identity, readable exact English disclaimer and SECURITY policy. Review content, section order, theme-aware graphics and navigation, not only file existence. Keep project-specific explanations and cautions; do not substitute another project's business content.

Before publishing, review actual README rendering in light/dark desktop and narrow light layouts, including contrast, spacing, links/images, readable disclaimer and anonymized screenshots. Record the reviewer, immutable source revision, document/image hashes and distinct captures outside the repository. Missing or changed content/evidence blocks publication; automated text checks do not establish visual quality or owner consent.

For Nico77600 publications through the local github-release procedure, the common parent instructions and pinned documentation standard apply. The Prepare/Merge/Release security gate requires its documentation review record and executes the documentation gate in Reviewed mode. Content-only diagnostics never authorize publication. Do not overwrite tracked instructions in existing clones with this template or silently weaken a gate for a different layout.
