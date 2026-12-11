# API-01 return

**Verdict: PARTIAL — SPECIFIC DESIGN DECISIONS OPEN**

The dedicated worktree is `design/3.0-public-surface-api01`, based on commit `f649c43f9897a360fa484a7bbc3fc1c979f21649`, tree `889f3cb6a6611d3821038dbbc94f6f66c01f7775`. It was created from the retained candidate bundle with SHA-256 `5d736c91b35c455ae9765e2925f6d2eb642d26a3d7ef7368d085f5bfa23e4861`. Although the clone reports `--is-shallow-repository=false`, its candidate commit names parent `667c4ae75fc29c4a35077f40cf13efeee01d24d0` which is absent: ancestry cannot be traversed and no unverified ancestry claim is made. The qualification worktrees were not modified.

The published tag `2.0.0` resolves to commit `390016a96a64a558bdc7844a0a456bf601156307`, tree `6c78358181e62aced96109870e2f09b11ed1be01`. The local repository's `main` and `origin/main` references are stale at `187b177fb5922f2e19b1849d99f4f8d2bc9abe68`; the previously reported integrated main commit is absent locally. This candidate is the Q1-T34 source, not a declaration that hosted main has been freshly inspected. Its qualification remains PARTIAL under the existing Q1-T34 evidence.

Swift 6.4.2 (language mode 6) emitted public Liquid symbol graphs for both exact sources on macOS ARM64. The published graph contains 332 symbols and candidate graph 382; all 332 published precise identifiers occur in the candidate. Their complete graph records and relationship records are retained. This does not establish semantic or source compatibility, other platform availability, or exhaustive source-level defaults. The census includes generated symbol records and conformances; 51 current and 48 published graph symbols have no compiler source location, typically synthesized. The inventory intentionally flags per-declaration purpose, semantics, recommendation and migration as pending rather than inventing conclusions.

The current consumer probe and its actual execution receipt are retained, including the first failed platform-floor and second failed measured-result attempts. The source-grounded draft includes nine proposed decision directions, ten scoped journey examples, a preliminary capability matrix, a diagnostics contract and migration/backlog notes. A small isolated request/report type sketch was type-checked against the candidate module; it implements no rendering, error behavior or accepted public API. The capability matrix needs exhaustive combination and admission tests.

## Remaining work before ratification

1. Review every symbol's semantics, platform availability, overload/default behavior, exact recommendation and 2.x migration. Compile representative 2.x consumers and compare behavior.
2. Expand the render matrix with compiler-positive/negative witnesses and actual capability, resolver, failure-precedence and callback tests.
3. Ratify a concrete typed request/report signature and structured diagnostic codes, source identity, error mapping and CLI contract; validate concurrency and limits.
4. Extend all ten journeys beyond the current scoped witness, including genuine recovered diagnostics, cancellation, clock, profile and large-scale registry reuse.
5. Keep existing Q1 sanitizer, performance-evidence and hosted admission obligations independently open. No production API, parser cutover, remote transfer, merge or release was authorized.

See `PUBLIC-API-INVENTORY.json`, the raw symbol graphs, `PUBLIC-API-3.0-RFC.md`, `RENDER-CAPABILITY-MATRIX.json`, `DIAGNOSTICS-CONTRACT.md`, `MIGRATION-2X-TO-3X.md`, `API-DECISIONS.md`, `CONSUMER-JOURNEYS.md` and `IMPLEMENTATION-BACKLOG.md`. The evidence manifest binds the local return.
