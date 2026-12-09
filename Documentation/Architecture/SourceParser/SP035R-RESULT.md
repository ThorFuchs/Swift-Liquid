# SP03.5R-R1 — first integrated development result and remaining closure

**Disposition: PASS_FOCUSED_DEVELOPMENT_ONLY (owner-reported target replay; complete summary checked). SP03.5 and SP04 remain open.**

Tested commit: `e8bffe53fb422ec428a07e0553f828becfeb79c2`  
Tested tree: `981a9057957223a319678c8802289543f3a5192b`

## Evidence custody

The owner returned a complete JSON runner summary for the 9 December 2026 run. Pasted transport SHA-256: `703fae2439ea2b226f581b1037771ae6f2a08a0ba345261c9346f4822bd6bed0`. The summary was parsed and its family counts, status/exit/timeout fields, mode totals, diagnostic totals and reported custody checks independently reconciled. This does not constitute independent inspection of the raw result rows, binary artifacts, archived manifest or all individual source snapshots. Preserve the original HOLD at a3a657b0.

The R1 replay reports 12/12 family completions, 1348/1348 JSON observations, zero failures, zero unobserved, zero blockers. FrameTapeControls reports the separate completion marker `frame-tape-controls-ok size=52 stride=56 alignment=8`. All 24 build/run process receipts report exit zero and no timeout. The 79 selected inputs and exact expected HEAD/tree match. Apple Swift 6.4.2, driver 1.168.6, arm64-apple-macosx27.3.0. Build seconds total 552.407; control-run seconds total 3.455 (not end-to-end wall time or comparative performance).

Of 37 custody checks, four match exactly; 33 report the same metadata-only network node-name difference relative to baseline. First observed at LeafGrammarControls/after-build. No reported material change. The old HOLD's discarded comparison cannot establish its precise historical cause. Do not copy local hostnames into the repository. The R1 narrow observational policy is exercised on target and no other material field is exempted.

Baseline receipt SHA-256: `0ef5754bfd943b85ac2c8d91de9a375b7e4301cd2398d2686c517e0653c17751`.

## Integrated family evidence

| Family | Passed | Lax | Strict | Strict2 |
|---|---:|---:|---:|---:|
| FrameTapeControls | separate PASS | — | — | — |
| LeafGrammarControls | 125 | 44 | 43 | 38 |
| MixedBlockControls | 136 | 45 | 45 | 46 |
| CaseIterationControls | 226 | 75 | 75 | 76 |
| CompositionGrammarControls | 161 | 50 | 49 | 62 |
| SystemProfileControls | 145 | 47 | 47 | 51 |
| AssignmentGrammarControls | 155 | 51 | 51 | 53 |
| AssignmentRHSControls | 77 | 27 | 25 | 25 |
| OutputCaptureControls | 80 | 28 | 26 | 26 |
| FilterGrammarControls | 77 | 29 | 24 | 24 |
| LookupGrammarControls | 61 | 27 | 17 | 17 |
| FilterLexicalControls | 105 | 41 | 32 | 32 |
| **Total** | **1348** | **464** | **434** | **450** |

The passing current assignment-target inventory includes 81/81 reported equal reason pairs. This closes the three historical foo? reason differences in that family at the tested tree, not the complete assignment diagnostic contract.

## Remaining diagnostic evidence

| Reported class | Count |
|---|---:|
| exactReason | 114 |
| differentReason | 81 |
| experimentalUnsupported | 133 |
| nativeOnly | 16 |
| noReasonPairReported | 1004 |
| Total | 1348 |

There are 328 explicit reason pairs, of which 214 are nonmatching. The 133 experimental unsupported observations already reject but do not establish the public syntax category/reason. The 81 differing reasons also remain to be resolved or individually reviewed. The 114 exact reason comparisons alone do not prove coordinate, diagnostic origin or category fidelity. Native-only observations comprise six numeric-capture safety rows and ten scope guards (three filter grammar, five lookup grammar, two filter lexical). The 1004 rows without reported reason pairs are not automatically positive cases or diagnostic failures; inspect their actual harness assertions before assigning additional obligations.

## Next tranche: complete policy closure

The original [V3 integration master plan](V3-INTEGRATION-MASTER-PLAN.md) remains authoritative. Its SP03.5 gate requires the full retained portable tag inventory, mode/profile-specific grammar, exact reviewed divergence dispositions, typed diagnostic and source-origin contract, and resource invariants before SP04. The [machine-readable residual inventory](SP035C-RESIDUAL-INVENTORY.json) freezes the source-backed starting queue. It contains 29 textual unsupported throw sites in the native shared candidate (27 expression, one framing, one assembly), eight in historical alternate routes (seven SourceParser, one SPFramer), and the 41 retained tag-inventory rows (21 opening/container identities, 13 contextual directives, seven explicit out-of-scope storefront extensions). These are distinct inventories, not additive case counts or a proof of runtime reachability.

1. Acquire the actual replay-evidence.tar.gz, verify the receipt manifest and raw receipts against the summary, and extract the 214 concrete nonmatching reason rows plus native-only dispositions. Preserve exact observation identities and historical reason pairs; do not silently regenerate expected outcomes.
2. Map each native unsupported site to exact legacy-admitted constructs or a genuine rejected-input boundary, using the existing harness and frozen oracle. Treat source bytes, lexer precedence, original owner and public failure projection together. Review whole-tag/container behavior and known nonterminal quote, argument-position dollar, digit-leading lookup/filter and combined-recovery gaps. A site may serve both valid and invalid input; do not globally replace unsupported with syntax. Existing bounded safety changes require explicit disposition. Preserve strict2 and extension-profile separation.
3. Close the public diagnostic projection (reason, category, line/scalar column and original source identity including partials) using existing ownership and budget primitives. Retain the approved SP03.1 quote divergence register without broadening it. Operational limits and cancellation must remain terminal. Do not report closure until each bounded obligation has evidence or a reviewed decision.
4. Review the full 34 in-scope tag identities and the eight historical route sites; complete resource and caller/target membership audit. Replay the existing 12 families plus necessary new focused controls on an exact successor. Only after SP03.5 closure integrate the sole production compile route in SP04, followed by full SP05 qualification.

The tested commit is the integrated comparison baseline; this result record and inventory do not alter parser code, expected fixtures, production routing or release status. No new test count is claimed.
