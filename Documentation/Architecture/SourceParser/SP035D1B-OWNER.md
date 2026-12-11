# SP03.5D1B-owner — complete output entry authority

Status: implementation candidate; target compilation and replay pending.
Parent: 027fc599439268130efbf5451d3ed03ffe865ed6; tree baa4ac75d79ac652f46db7acb18117652e904adc.

## Predecessor result

Owner return at exact parent commit/tree: Apple Swift 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1), driver 1.168.6, arm64-apple-macosx27.3.0; empty porcelain section; d1b-tag-boundaries-ok alias-acceptance=72 owner-rejection=48 plain-tag-rejection=120; frame-tape-controls-ok size=52 stride=56 alignment=8; exit 0. This verifies the reported 240 tag boundary subobservations and separate FrameTape gate. The console records dense inert workloads (count, bytes, work): (128,541,[541,561,386,0,3,1]), (256,1053,[1053,1073,770,0,3,1]), (512,2077,[2077,2097,1538,0,3,1]), (1024,4125,[4125,4145,3074,0,3,1]), (4096,16413,[16413,16433,12290,0,3,1]); one frame each. Descriptive logical-work measurements, not matched wall time or release performance evidence.

D1A's four focused exits remain owner-reported PASS; the original three quote scope characterizations are not yet available. Do not infer the missing legacy observations or reopen a frame boundary without them.

## Entry authority correction

The prior SOExpressionReader guarded the conditional quote witness at initialization and at expression entry, but a reader initialized with completeOutput could still call header/condition entry points. A caller could also request completeOutput for an ordinary child payload or pass allowEmpty to a generic reader. No public production call has been demonstrated to exploit those paths. Close the internal admission seam before changing nonterminal quote ownership.

Replace the payload's nativeOutput Boolean with a sealed-tape-minted output authority (none, historical, native). A child or consumed header operand receives none; even an equal-range child cannot grant complete output. A native complete output requires the selected complete-output entry, irrespective of trim. Historical full outputs retain their generic ordinary-expression probe for existing comparison tooling, but still must have full output authority to select completeOutput. In the complete-output reader deny all sixteen header/condition methods, and incompatible allowEmpty/assignmentRHS entry combinations, before cursor movement or work charge. A plain closing delimiter permission and output-specific diagnostics are available only in the complete-output entry. Preserve the existing typed rejection outcome for a wrong expression entry; do not throw a public syntax error for an internal ownership fault. The correct native grammar and terminal quote discharge remain unchanged. The source buffer, frame event representation, original source, parser mode, profile, AST, and work on normal entry paths are retained.

The existing FilterLexicalControls stray-quote-owner-custody row now requires all sixteen header/condition denial transitions and two wrong expression-policy denials, cursor/work immutability, then exact conditional quote discharge on the unchanged reader. Ordinary plain and trim-marked native outputs each check rejection of child-minted output, generic full-output entry and generic allowEmpty policy, followed by correct admitted digit-leading filter output. This is 24 new negative subchecks (16 + 2 + 2*3), plus positive reuse/authority controls in one existing row. Existing raw-span, child, generic-init and rejection-only frame assertions are retained. The test records entryAuthorityEvidence, not fabricated primary observations. Retain all 105 FilterLexical rows and 61 frozen reasons; no new primary observation identities.

## Replay and next step

Run FilterLexicalControls, FilterGrammarControls and FrameTapeControls, on the exact successor. The two JSON receipts total 182 rows. Return the three remaining D1A characterization scopeEvidence rows (leading-dash-quoted-pipe-scope, stray-quote-following-text-scope, stray-quote-before-filter-scope); the same unchanged characterization harnesses execute in this replay. This avoids requiring a second old archive transfer merely to recover their actual reference results. Preserve D1A receipts as historical evidence.

All source and harness changes are experimental. No production, frozen fixture, package, main, release or tag change. The new candidate has not been compiled or run on Apple Swift 6.4.2. The remaining quote/framing, static unsupported/tag inventory, diagnostic source origin and resource closure still gate SP04.
