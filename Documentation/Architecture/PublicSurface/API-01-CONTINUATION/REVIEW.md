# API-01 continuation — compatibility and render matrix

Candidate `f649c43f9897a360fa484a7bbc3fc1c979f21649`, tree `889f3cb6a6611d3821038dbbc94f6f66c01f7775`; published 2.0.0 `390016a96a64a558bdc7844a0a456bf601156307`, tree `6c78358181e62aced96109870e2f09b11ed1be01`. No implementation change is proposed by this review.

## Declaration-by-declaration proposal

`DECLARATION-REVIEW.json` has one record for each of the 382 compiler symbol identities, including source/line/commit where emitted, declaration and documented purpose, exact compiler metadata comparisons, relevant conformance relationships, source-file digest comparisons, a proposed 3.0 classification and migration note. All classifications are proposals for ratification. All behavioral compatibility fields remain **not established**; an identical declaration or source file is not proof that indirect dependencies behave identically.

All 332 published identities occur in the candidate with identical compiler-rendered declarations, function-signature metadata, generic metadata, availability metadata and documentation comments in the two macOS ARM64 graphs. Of these, 243 have byte-identical declaration source files, 41 are in changed files and 48 lack emitted declaration locations. The 50 candidate-only identities are development-only, not published 2.0 APIs. The compiler graphs have no removed `conformsTo` relationships; 24 candidate relationships are additional. These counts do not constitute an ABI, cross-platform or exhaustive semantic guarantee. Source diffs for the three changed public-declaration files are retained in `evidence/`.

The 41 affected declarations live in `LiquidEngine.swift` (29), `LiquidTemplateInspection.swift` (6) and `LiquidTemplate.swift` (6). Public type or property declarations in a changed file are not assumed to be themselves changed. The template constructor gained a post-validation cancellation checkpoint and inspection gained a final checkpoint; render machinery also gained host capabilities and internal changes. Their wider error precedence and dependency effects still need individual executable review.

A representative 2.0 consumer type-checked with Swift 6 against both modules. A second consumer ran on both baselines and produced byte-identical six-line observations for a raw value, parsed reuse, exact partial, metrics fields, recovered filter failure and throwing filter failure. These are scoped witnesses, not exhaustive compatibility or binary compatibility claims. Logs, source and commands are retained.

## Render capability matrix

`RENDER-CAPABILITY-MATRIX.json` contains 80 individually compiled Swift 6 calls: raw/parsed root × dictionary/lazy resolver/exact registry/closed system × host presence × throwing/located/recovering/metrics/recovering-with-metrics. Each row points to its exact source and compiler output. Of these exact call shapes, 26 type-check and 54 are rejected. Rejection means that call does not type-check; it is not proof that all alternative spellings or future designs are impossible.

| Root / composition | Ordinary values | Host roots |
|---|---|---|
| Raw / dictionary | throwing, recovery, metrics, recovery+metrics | throwing, recovery |
| Parsed / dictionary | throwing, located, recovery, metrics, recovery+metrics | throwing, recovery |
| Parsed / lazy sources + resolver | throwing, located, recovery | recovery |
| Raw or parsed / exact registry | throwing, recovery, metrics, recovery+metrics | no tested call type-checks |
| Parsed / closed-system environment + registry | throwing | no tested call type-checks |
| Raw / lazy resolver or closed-system environment | no tested call type-checks | no tested call type-checks |

A separate executable probe observed lazy partial preparation ignoring an invalid unused source, while exact-registry preparation rejected that source before a filter callback. It observed host then resolver callback order, no callbacks during inspection, a recovered filter diagnostic, propagation of an unexpected host error, and distinct composed/decomposed registry names with `.liquid` fallback. Its Synchronization helper requires macOS 15, so this runtime witness does not establish execution on the declared macOS 14 floor. The original failed attempt targeting macOS 14 is preserved. It does not cover every supported combination, admission failure, resolver behavior, cancellation or profile.

## Open review

- Inspect each declaration's behavior through its transitive implementation and populate a verified semantic decision. Proposed retention is not evidence that behavior is unchanged.
- Extend 2.x consumers to overload resolution, defaults, errors, profile/capacity changes, property semantics and other deployment platforms.
- Complete runtime pre-effect, collision, resolver authorization, resource, cancellation and profile tests across admitted capability combinations.
- Ratify the advanced request/report and diagnostic design only after those constraints are known. Prior Q1 sanitizer, performance and hosted admission obligations remain independently open.
