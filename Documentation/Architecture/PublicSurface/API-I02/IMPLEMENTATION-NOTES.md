# API-I02 implementation notes

The CLI keeps the existing parsed-partial render and source-dictionary dependency routes. It discovers protected paths before input reads, checks resolved paths and file identities before rendering, and repeats destination checks before delivery. Filesystem mutation between checks and operations is still a race; no confinement claim is made. Output and metrics are independent deliveries.

The report route now carries a known selected partial identity through lazy and exact-registry syntax errors. It obtains the stored key rather than a canonical-equivalent requested name. Recovered runtime issues similarly identify the stored parsed or lazy partial without altering compatibility diagnostic text. If a node belongs to a known root or partial but was produced from rewritten multiline input, its source identity is retained while line, column and byte extent remain unavailable. Exact original-source byte ranges and verified rewritten-body coordinates require the separately authorized SOEP production integration.

The API-I01 tests `lazyPartialSyntaxErrorIsNotReportedAsRuntime` and `exactRegistryParsesUnusedPartialAndRespectsMode` previously asserted an absent source. API-I02's ratified source-identity contract intentionally changes those two assertions to the selected partial plus an unavailable extent. Their original assertions, test-first failing observations and predecessor commit remain preserved. The predecessor CLI `--version` assertion similarly changes from `2.0.0` to `development` for an unversioned source build. Its original assertion and failing run are retained.

The raw API-03 diagnostic schema and all six library codes remain unchanged. No byte range is reconstructed from error text. CLI diagnostics are bounded by the encoded JSON size and do not claim that callback-originated messages are sanitized.

The dependency CLI capacity assertions in `Scripts/check_dependencies.py` now require exit 6 for `dependencyTemplates` and `dependencyNameBytes`, as ratified for resource exhaustion. Their original exit-1 assertions and the failed API-I02 native attempt remain preserved.

Dependency inspection uses a package-scoped seam around the same admission, parse and graph implementation to retain the actual root or partial identity when parsing fails. Public inspection methods continue to throw their existing errors. The seam does not change public API, reparse a source or reset a budget.

On volumes reporting case-sensitive names, normalized path comparisons use exact UTF-8 bytes; existing-file device/inode checks still reject hardlink aliases. On volumes reporting case-insensitive names, path comparison is conservative. The observed macOS case-sensitive and case-insensitive tests do not establish all Linux filesystem behaviors.

The metrics destination uses `MetricsFile` for its protected-role preflight instead of repeating the same preflight in the command. Alias checks remain before input reads, filesystem metadata failures remain terminal, and both the supplied and retained destination identities are checked again before the independent metrics write. The initial focused timing and comparison are retained separately; they do not establish release-performance acceptance.
