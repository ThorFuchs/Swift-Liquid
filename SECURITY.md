# Security reporting

Report vulnerabilities through
[GitHub private vulnerability reporting](https://github.com/ThorFuchs/Swift-Liquid/security/advisories/new).
Avoid public disclosure of exploitable details or confidential input data.

The engine evaluates Liquid source without executing Swift or Ruby source code.
Partial sources are explicit; the library does not fetch URLs or read template
files. Resource limits and cancellation are operation controls, not a process
sandbox or a guarantee about process RSS. Applications remain responsible for
output escaping, input policy, and publication of rendered content.

## Supported versions

| Version | Security fixes |
| --- | --- |
| Latest release line (currently 3.0.x) | Yes, in the next patch or minor release |
| `main` | Yes |
| Earlier release lines (2.x and before) | No; upgrade to the latest release |

Report against the latest published release or the current `main` revision.
Include the affected version even when the issue was first observed on an older tag.
Include the exact resolved commit, compiler/OS, minimal affected input and resource
profile. Fixes are developed on `main`; older release lines have no promised
backport window. Published tags remain unchanged. See [SUPPORT.md](SUPPORT.md)
for maintenance scope.
