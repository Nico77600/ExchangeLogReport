# Severity bar for code-analysis findings

This is the written rule for when a finding of an analysis tool holds back a release. It describes the process; it is not a service commitment, and the project is maintained on a best-effort basis.

## What is analysed

| Tool | Scope | Today |
|---|---|---|
| CodeQL | GitHub Actions workflows, the report page script (`package\templates`), the production C# sources (`package\src`, manual build) | Advisory. CodeQL does not analyse PowerShell. |
| PSScriptAnalyzer (version pinned in `.github\scripts\Initialize-CIModules.ps1`) | The tracked PowerShell sources of `package\` | Advisory. A syntax error or an analyzer failure fails CI. |
| .NET security analyzers (Microsoft.CodeAnalysis.NetAnalyzers, category Security: CA2100, CA3xxx, CA5xxx) | `package\src\*.cs`, in the CodeQL job | Informational. |

## What holds back a release

A release is not published while one of these is open and not triaged (see below):

1. A CodeQL alert of high or critical security severity in production code, and any CodeQL `actions` alert about script injection, an untrusted checkout, excessive permissions or an unpinned action.
2. Any finding of the .NET security analyzers in `package\src`: that code parses log content and runs in the customer's process.
3. A PSScriptAnalyzer finding of severity Error, and a finding of any of these rules at any severity: `PSAvoidUsingPlainTextForPassword`, `PSAvoidUsingConvertToSecureStringWithPlainText`, `PSAvoidUsingUsernameAndPasswordParams`, `PSAvoidUsingInvokeExpression`, `PSAvoidUsingBrokenHashAlgorithms`.

Everything else (information-level findings, style and naming rules, `Write-Host`, positional parameters, `ShouldProcess`, quality alerts that are not security alerts) is recorded and handled in normal work. It does not hold back a release.

## Triage

A finding of the blocking classes stops holding back a release only when it carries one of these written outcomes:

- **Fixed**, with the change that fixed it.
- **False positive**, with the reason the code is safe.
- **Not reachable**, with the reason (test-only code, never shipped, never run with untrusted input).
- **Accepted risk**, a decision of the maintainer with the reason and what limits the exposure.

A dismissal without a reason does not count. CodeQL alerts are dismissed in GitHub with the matching reason; the outcome of every blocking-class finding is also kept in the maintainer's private record, which is read before each release and whenever a tool or a rule set changes version.

## Applying the bar

The bar is applied by the maintainer when preparing a release, from the CI job summaries and the code scanning alerts. Making any of these checks a required status is a separate step that follows successful runs of the check on GitHub; this document does not change what is required.
