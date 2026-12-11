# SP03.5C5 — integrated reason closure and path to 3.0

**Disposition: PASS_FOCUSED_DEVELOPMENT_ONLY; all 328 previously reported reason pairs match. Production integration remains gated.**
Recorded 2026-12-09 from the owner's complete replay-evidence archive and independent receipt review.

## 1. Evidence binding

- Tested commit: `d29fca032dfc58bc2b5a74da6a25e76579dee485`
- Tested tree: `7ffd782755d27b3abb581bd43bc0fe8029e3ff4d`
- Previous integrated baseline: `e8bffe53fb422ec428a07e0553f828becfeb79c2` / `981a9057957223a319678c8802289543f3a5192b`
- New archive: 135781 bytes; SHA-256 `65c9ca38d1d44019ce61f1df560685b154e029162a7346c2ba87bfd23be5774c`
- Receipt manifest SHA-256: `9fefd979f1df38abffb8371a56190ff308890c79dba2574701694da1c00a562a`
- Replay summary SHA-256: `f14f55c09e8631d3046e087dac4a90e45f6ca578953aba9d180002b2db5e68d2`
- Diagnostic ledger SHA-256: `2527654679bf2e67ae04a38a4e46b748ab0fdbaf361c4e53415075a197dbad85`
- Custody baseline SHA-256: `4434fdd319f12d9463876dd52f85032175532ad9f57b2431adf58f507ce9555b`
- Original archive SHA-256: `7894bbd0cbbaabc61b7be1871ceebca21d3488af3ff0b075fd4e0d8e651fe790`

All 175 archive members are distinct regular files with safe relative paths. All 174 manifest entries agree with the archived path inventory, sizes and SHA-256 values. The eleven JSON receipts reconstruct 1348 unique family/id/mode keys (464 lax, 434 strict, 450 strict2); every row passed and all summary counters agree. All twelve build and run exit receipts are zero, with no reported timeouts; the separate FrameTape completion marker reports size=52 stride=56 alignment=8. All archived stderr files are empty. The 37 custody snapshots match the baseline in all material fields (7 exact, 30 nodename-only); final snapshot equals custody-after. The 79 Git blob identities match the selected Git tree entries in sorted path order. Observed toolchain Apple Swift 6.4.2, driver 1.168.6, arm64-apple-macosx27.3.0. Summed build/run durations 518.513/3.091 seconds are descriptive only, not a matched performance experiment.

The raw rows exactly reconstruct the 344-entry diagnostic ledger. The two archives have identical 1348 observation keys, 328 paired-reason keys and 16 native-only keys. All 328 original legacy reason strings are byte-preserving in the parsed receipts; all 328 native strings now match. The 214 keys with requiredReason are exactly the original mismatching keys, and all 214 required/legacy/native strings agree. The sorted canonical obligation representation from the five repository registers also matches the receipt representation by length and FNV-1a-64 fingerprint (24599 UTF-16 code units, 8f629a1febb9f72f; consistency check, not a cryptographic proof). The 1004 observations without explicit reported reason pairs remain distinct. The 16 native-only guards are not legacy passes.

| Reported class | Baseline | C5 |
|---|---:|---:|
| exactReason | 114 | 328 |
| differentReason | 81 | 0 |
| experimentalUnsupported | 133 | 0 |
| nativeOnly | 16 | 16 |
| noReasonPairReported | 1004 | 1004 |
| Total | 1348 | 1348 |

The original archives are owner-held evidence, not embedded here. This review checks receipt consistency and repository identities, not independent target execution, unarchived executable bytes or compiler distribution attestation. Do not copy machine-local paths or hostnames into the repository. No new test execution or production qualification is claimed.

## 2. Concrete residuals at the tested commit

The focused reason closure does not demonstrate all grammar or all public diagnostic coordinates, categories, origins and precedence.

The 16 native-only rows split into six numeric-capture safety rows (two values, three modes; do not invoke the unsafe legacy conversion merely to obtain comparison evidence) and ten experimental scope guards:

- FilterGrammarControls: leading-dash-quoted-pipe-scope, leading-dash-dollar-scope, leading-dash-combined-recovery-scope.
- LookupGrammarControls: digit-bracket-tail-scope, digit-filter-tail-scope, digit-dot-bracket-tail-scope, digit-dot-filter-tail-scope, two-missing-bare-closes-scope.
- FilterLexicalControls: stray-quote-following-text-scope, stray-quote-before-filter-scope.

All ten remain explicit lax scope boundaries, not claims that legacy rejects the same source. First characterize the exact legacy sources in the pinned safe comparator; adopt bounded compatibility behavior or a reviewed decision. Keep the six safety rows and document the intended numeric-capture domain before production admission.

Static census of SPFailure.unsupported constructions, exact source blobs:

| File | Blob | Sites |
|---|---|---:|
| PrimaryExpression.swift | 578121190f23dd9ab04c91eb5de567d811582d5b | 28 |
| FrameTape.swift | 5b6c0b2bed1acd3458223273d598ecae7b412399 | 1 |
| DirectAssembly.swift | 0e98efaee44d5b700be39bd1616b8a013a1c0214 | 1 |
| SourceParser.swift | 14d2bcb923ba5567300eb515c35189fd52f03433 | 7 |
| Framing.swift | 39d9bba3d4fe570c9a34b7bf78503073d44823e3 | 1 |
| Total | | 38 |

These are textual sites, not defects or a proof of runtime reachability. In the first three files the 30 sites include expression/recovery composition, quote/dash handling, terminal suffix and digit lookup, condition/comparison, identifier, liquid framing and statement dispatch. The eight in older files require caller review; notably SourceParser.swift:validateConditionWork is still called by native directCondition. Do not mark the entire older-file inventory unreachable. The old 37-site SP035C-RESIDUAL-INVENTORY remains historical; reconcile removed, changed and added sites on the successor instead of silently editing its baseline.

The retained tag inventory contains 21 opening/container identities and 13 contextual directives within scope; seven storefront extensions stay excluded. Review the 34 in-scope entries for complete mode/profile/owner behavior, not as 34 unimplemented tags.

## 3. Proposed remaining implementation sequence

The existing [V3 integration master plan](V3-INTEGRATION-MASTER-PLAN.md) is authoritative. The following two consolidated closure waves are proposed execution subdivisions of SP03.5, not new release scope or a reason to postpone cutover for indefinite micro-waves.

### SP03.5D1 — grammar and rejection boundary closure

Start with the exact ten scope guard sources above. Compare retained legacy admission, AST/inspection, rendered bytes and error phase/reason as appropriate. For rejected input, retain no executable authority; for accepted input, reuse the existing bounded primary/filter/assembly machine. Characterize neighbors, both profiles, all modes and opaque/multiline/cross-owner cases. Include nonterminal stray quote handling (following text/filters), digit-leading bracket/filter tails, leading dash and recovery combinations, missing brackets, generic invalid tag/statement and remaining condition/expression tails. Inspect the existing frozen corpora and tag register to find positive and negative gaps outside the current focused inventory; do not rely solely on the 328 reasons. No second lexer or fallback.

Deliver a reconciled site/tag/guard register with exact witness and bounded disposition for each, and focused target replay. Exit: no unresolved admitted-syntax refusal and no silently waived in-scope compatibility obligation; safety/domain changes recorded, invalid syntax mapped or explicitly reviewed, historical-only routes identified with actual callers. Newly found gaps remain open, not converted wholesale to syntax or waived for release.

### SP03.5D2 — diagnostic provenance and resource closure

Complete the typed public error projection, with original source ownership and selected stored partial identity as specified in API-I02. Check anonymous/public compile, root, selected lazy partial, exact-registry partial, dependency inspection, multiline liquid and CLI/report. Preserve reason/category/phase/line/scalar-column and unavailable-extent policy; do not manufacture spans from a message or infer named identity from an experimental string. Compare lexical-vs-parser precedence within owners and across constructs; preserve the bounded reviewed divergences separately.

Review the experimental source-derived parseWork budget (saturating 32 * admitted bytes + 4096, optional test ceiling only), cancellation in admission/framing/grammar/validation/diagnostic projection and exact depth/resource boundaries, including malformed inputs. Decide/document the production limit contract; maintain existing cumulative sourceBytes across root/partials and value/render limits. No public parser-selection flag or public work-ceiling knob. Prove no partial AST or callback execution on rejected/limited/cancelled admission.

Exit: reviewed complete policy and resource disposition, fresh integrated replay of current families and new bounded witnesses, explicit diagnostic category/location/origin and limit evidence. No production routing until SP03.5 closure.

### SP04 — production cutover

Separate reusable native source, frame, expression, assembly, diagnostic and validation components from the experimental/legacy routes. Install one internal compile entry in the Liquid target taking original source, logical origin, mode, profile and limits; retain existing immutable AST, renderers, inspection and public API.

Route LiquidTemplate and LiquidEngine.compile, string render/report, eager/exact and lazy partials, dependency inspection/CLI and both profiles through this entry. Parsed templates reuse admitted AST with required limit checks, not reparse. Keep the retained comparator externally buildable from immutable pre-cutover Git objects. Audit all references and target membership; migrate tests of Lexer/Parser internals to equivalent verified contracts or external comparator, preserve original evidence. Remove obsolete production frontend and rewritten multiline parser path; no runtime fallback, no duplicated grammar, no new package dependency/product. Preserve one Liquid library plus liquid executable.

Exit: actual package builds, focused public/partial/CLI tests and independent consumer succeed; call graph/compiled inventory prove one production authority. Freeze exact candidate commit/tree, update extraction provenance and 3.0 change register. Development replay is not release qualification.

### SP05 — qualify the actual candidate, then SP06 publish

Follow [master plan](V3-INTEGRATION-MASTER-PLAN.md#5-deferred-qualification-and-release-closure), [release gates](../../ReleasePlan.md) and [RELEASING.md](../../../RELEASING.md). Run complete native/safety on macOS ARM64, Linux x86_64, Linux ARM64; retained ownership/depth/cancellation controls; actual public routes through pinned Golden Liquid (1098), authored probes (221), Ruby grammar (337), date filters (376), independent Shopify liquid-spec (5112 expanded variants in adopted suites) raw/reviewed profiles. These are planned existing inventories, not new results or necessarily disjoint totals. Preserve exact fixture bytes, exclusions, reference conflicts and approved dispositions. Check AST/output/inspection/dependency/callback/metric/error contracts, both profiles and independent consumers. Perform simulator, docs and installation gates. Only after functional closure run matched performance and review all required flags; retain actual measured evidence.

Prepare the nine exact-source release lane receipts and archive/rebuild/reproducibility checks according to RELEASING.md and Scripts/prepare_release.py. Complete 3.0.0 notes and CLI/version identity before final exact-source qualification. Review material regressions rather than set passing status manually. Qualify the actual final release commit (not merely a PR merge tree). Publish the immutable version tag/release only after explicit maintainer authorization, then verify fresh SwiftPM consumer resolution.

## 4. Immediate next action

Execute SP03.5D1 starting with the ten explicit native-only scope guards and a source-bound reconciliation of the 38 static sites. Keep the integrated C5 tree immutable as the comparison baseline. Use one compact closure register rather than multiplying isolated reason waves. Do not begin production cutover or commission full release qualification until the relevant predecessor gate is met.

This result/plan record is documentation only; the tested C5 commit retains all evidence. No parser, harness, fixture, package, main, release branch, tag or published release change is made by this documentation successor.
