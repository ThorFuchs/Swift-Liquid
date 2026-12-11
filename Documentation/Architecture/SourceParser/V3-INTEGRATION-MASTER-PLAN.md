# Swift-Liquid 3.0 — Source-Owned Parser integration master plan

**Status:** architecture and implementation plan; no production cutover, release admission, new qualification commission, or change of public API is claimed by this document.

**Decision:** Swift-Liquid 3.0 must ship one source-owned production parser, not the existing parser plus an experimental alternative. Complete the architecture and implementation before commissioning additional release qualification. Keep narrowly scoped development tests as part of implementation. Work directly on a dedicated integration branch, in small reviewable commits; no delegated implementation session is required.

## 0. Immutable starting point

- Pre-cutover source: `61343618db57c7e07465738ee78c66a2ab50d3e9`
- Tree: `55a246cf2d060c1e383f33a373bcdb4d3544b6a0`
- Branch: `work/rc1-lsan-closure` (preserve unchanged)
- Inventory SHA-256: `0ec71b091d9857bee1523823ce9d731fb334a93ced4b359e8d80e60be635c44c`
- `release/3.0` remains `2f4bd7332b9906476f11bcb2c9c5559606890927`; `main` remains `259687e877094f241b1c8dd13d16404f150c1426` at plan creation. Do not advance either during implementation planning.

Owner-supplied receipts for the frozen source: Native and Safety passed on Linux x86_64 and macOS ARM64, including 456 full test functions and 2,558 parameterized cases per full run; thread profile 28 functions and 12 parameterized cases. Linux regex differential replay 1,460,800 comparisons, zero differences, cache ASan exit zero. The already-authorized ARM64 workflow has been dispatched against this source; it may finish unchanged. Its outcomes are pre-cutover evidence only. Raw archives are not imported or independently sealed by this plan. No additional full-lane replay, benchmark run, paid worker dispatch, or release publication in this implementation wave.

The old 3.0 release candidate label is provisional: this is the qualified **pre-cutover baseline**, not a qualified Source-Owned Parser release. Existing results remain inspectable and are not rewritten.

## 1. Definition of done — start at the end

The final production package has exactly one source-to-semantic-AST authority. Every public root/partial source route uses it. Its path is source admission -> native frame tape -> bounded grammar/iterative assembly -> validated immutable AST. Existing renderer, AST semantics, public APIs, inspection, dependency graph, registry policies, reports, CLI and host-capability model remain the consumers. No implicit I/O, no new dependency, no public parser-selection flag, no parse-twice runtime or legacy fallback. A parse failure never triggers another parser.

Production must implement the full currently supported portable Liquid grammar across lax, strict and strict2 and the explicitly selected closedSystemV1 extension profile. Storefront-specific Shopify extensions are outside the adopted portable scope; do not broaden it. Existing behavior and exact reviewed changes are the comparison contract. A new accepted construct, rejection, error phase, resource-bound change, callback, diagnostic or output difference requires a bounded recorded disposition, not a blanket "improvement".

One immutable source identity, original UTF-8 bytes and validated scalar-boundary spans own all executable regions. Opaque/quoted regions remain inert; a branch/close can only belong to the innermost matching frame in the same liquid container. All grammar work uses invocation-owned finite admission, depth and work accounting with cooperative cancellation. Preserve source/partial and evaluator limits; do not turn operational failures or cancellation into syntax/recovery or publish partial AST. Explicitly document the derived parseWork resource contract (currently experimental) before production admission; no silent expansion of public limits. Preserve proven source identity and available coordinates; never manufacture extent. Existing unavailable extent remains unavailable.

The production package's compiled sources are clean: no alternative SPFramer/experimentalFraming, fused text-only prototype, duplicate assembly/projector, condition-only harness or dormant Lexer/Parser fallback is linked. Historical reference implementation and prototype comparators remain recoverable by immutable Git history and narrowly scoped external/test tooling, not a second production grammar. Keep license/provenance, pinned fixtures, reports and historical documentation. Do not delete test evidence to obtain a smaller repository.

Architecture complete and implementation complete are separate from release-qualified. Actual release candidate and release notes are finalized only after new candidate passes the independent gates and maintainer authorizes publication.

## 2. Source-bound audit — what can be reused

Read [SP00](SP00.md), [SP03.1](SP031.md), [SP03.1-R](SP031R-DECISIONS.md), [tag inventory](SP030-TAG-INVENTORY.json), [Q1-T32B](../../../Tools/SourceParser/Q1T32B/IMPLEMENTATION.md), [portable scope](../../ControlTower/PORTABLE-LIQUID-SCOPE.md) and [3.0 change register](../../Releases/3.0-Change-Register.md) as the prior design and decisions. The following observations bind the exact pre-cutover Git tree above, not an inferred future branch.

| Responsibility | Existing authority / evidence | Remaining work |
| --- | --- | --- |
| Source and budget | Tools/SourceParser/SourceParser.swift: SPSourceIdentity, SPSourceBuffer, SONativeSourceAdmission, SONativeCursor, SPBudget | Retain native ownership and accounting; separate reusable types from obsolete experimental entry paths. |
| Framing | FrameTape.swift: SOFrameTape.nativeFraming, SOOwnedPayload | Canonical native route; retain trim/opaque/multiline and negative ownership controls. Older SPFramer/experimentalFraming/fusedTextOnly are qualification oracles, not production paths. |
| Expressions | PrimaryExpression.swift: SPExpressionReader.primaryMachine; FrameTape.swift: SOExpressionReader | Reuse iterative bracket/range continuations; add bounded header operand reading and exact assignment/extension semantics, not a parallel expression parser. |
| Direct assembly | DirectAssembly.swift: SONativeInvocation.finish -> SPParser.parseDirect(tape:) -> assembleDirect | Generalize the existing conditional block stack to all standard families. Canonical route must not call legacy framing. |
| Existing production grammar | Sources/Liquid/Syntax/Parser.swift: parseNestedBlocks, parseForHeader, parseTableRowHeader, parseCaseWhenHeader, parseIncludeTag, parseRenderTag, parseCycleTag, admittedAssignmentTarget | Transfer semantics and policy, not token-stream parsing, into owned grammar; retain old implementation only as comparison oracle. |
| Immutable AST | Sources/Liquid/Syntax/ASTNode.swift, Expression.swift, Support/TemplateValidation.swift | Reuse .case/.for/.tablerow/.capture/.ifchanged/.cycle/.include and other cases; preserve semantic fields, ordered bindings, per-site identity, effective loop render plans; no duplicate AST. |
| Public route | Sources/Liquid/LiquidTemplate.swift:39–43 still calls Lexer then Parser; Package.swift excludes Tools/SourceParser | Replace centrally only after grammar closure. |
| Error/source contract | Sources/Liquid/LiquidError.swift, Support/ParserError.swift, Support/LexerError.swift, Syntax/DiagnosticSourceOrigin.swift; API-I01/I02 | Direct experiment currently maps SPFailure.syntax to a public syntax error, with a generic unsupported/invalidOwnership distinction; bridge established typed diagnostic and provenance contracts, including original line/scalar coordinates and report/CLI categories. Do not wrap cancellation or other operational errors as syntax. |
| Extension | LiquidExtensionProfile.swift: .standard and .closedSystemV1; Parser.swift propertyAccess; experimental template initializers hardcode .standard | Carry explicit profile through the single native invocation and bounded expression path. Preserve the five closed system property names, exact dot-versus-bracket distinction, standard-profile rejection and existing host authorization. No broadening. |

Production Parser.swift already has an iterative mixed-block assembly stack. Reuse its proven semantic transitions as a specification; do not copy the whole old parser or its token-driven frame mechanism. The direct experiment already has a typed conditional stack and original-source payloads. The smallest coherent design is one generalized owner-aware block machine, not one independently recursive parser per tag.

### 2.1 Portable tag closure inventory

The retained inventory has 21 opening/container identities: six previously admitted (comment, raw, doc, #, assign, echo), two conditional candidates (if, unless), twelve not-yet-migrated standard opening/leaf tags and one special container with incomplete general coverage (liquid). Code inspection confirms directStatement currently accepts assign and echo only and SODirectDirective selects if/unless and their transitions; other statements reach an explicit unsupported branch. Previously admitted does not mean complete production-equivalence.

| Group | Migrate or close | Non-negotiable semantics |
| --- | --- | --- |
| A leaf flow/state | increment, decrement, break, continue, cycle | Existing identifier spelling, syntax-mode suffix rules, ordered operands, grouping and unique immutable CycleSiteIdentity; renderer owns invocation state and control flow. |
| B simple blocks | capture, ifchanged | Correct owned open/close, names and body; same scope/capture and ifchanged behavior. No outward close search. |
| C case | case, when, else, endcase | Multi-value when (comma/or), branch order, fallback, pre-branch inert text, mode-specific diagnostics and reevaluation semantics. Preserve CaseBranch.otherwise distinct from expression values. |
| D loops | for, else, endfor, tablerow, endtablerow | Ordered attributes, offset:continue, reversed, range/iterable, empty branch, cols, bounds, duplicate/invalid attribute diagnostics, loop metadata and existing AST/effective render-plan fields. |
| E partials | include, render | Dynamic include vs quoted render, with/for/as, named binding order and duplicate behavior, lazy/isolated lookup, literal/dynamic dependency classification; original source provenance, no parser-side resolution, I/O or callbacks. |
| F common grammar | liquid, output, assign, echo, if/unless/elsif/else, comment/raw/doc/# and contextual closes | Complete mixed nesting and all supported statement families in owned multiline containers; preserve reviewed closing suffix, opaque/quoted and error recovery policy; no rewritten-source reparsing. |
| G profile and diagnostic closure | .standard / .closedSystemV1 and all three parser modes | Explicit profile propagation, system access, assignment-target policy, malformed headers, strict trailing/expected-token error contracts, UTF-8 coordinates and error origin. No implicit admission. |

The contextual directives are checked in their owners, including elsif/else/endif/endunless, when/endcase/endfor/endtablerow/endcapture/endifchanged and opaque endcomment/endraw/enddoc. No independent execution authority for a close. Unknown tags must retain the appropriate public language error; the experimental "unsupported" state cannot be a silent success. An unexpected internal ownership fault must fail closed, not become a successful parse or an expected fixture error.

## 3. Backward plan — derive dependencies from the final state

| Backward gate | Required predecessor | Why |
| --- | --- | --- |
| SP06 — release-ready single production authority | SP05 exact new integrated candidate evidence | Cannot transfer pre-cutover test counts to changed runtime. |
| SP05 — complete qualification, after implementation freeze | SP04 integrated clean package with sole route | Qualify the actual deliverable, not an experimental harness. |
| SP04 — production integration and clean repository | SP03 grammar closure and profile/diagnostic closure | No production fallback or unimplemented legal tags. |
| SP03.5 — integration-ready grammar | All tag families, mixed ownership, public semantic boundary | Bind compatibility decisions before routing public consumers. |
| SP03.2–4 — complete native grammar | One canonical owned payload reader and generalized stack | Each new family reuses shared ownership, budgets and AST. |
| SP03.2A — first implementation change | Frozen source, typed grammar contract, small focused tests | Small leaf slice proves the common pattern without changing the product route. |

## 4. Forward execution — the next implementation waves

We will implement directly on this branch, not delegate to a separate coding session. Each wave is a small code/test/documentation diff with actual compile and focused development results. No large full-suite, cross-platform or benchmark campaigns between every slice; do not confuse deferring formal qualification with skipping basic compile/regression checks. If an exact local Swift toolchain is unavailable, the user runs the short focused command in the established worktree; report that limitation honestly and retain red/green evidence.

**SP03.2A — leaf grammar and owned operand seam.** Review exact current operand and identifier rules against the frozen production parser; add one bounded cursor operation for tag-header operands that returns an owned consumed range/cursor state and the semantic expression, using the existing primary machine and shared budget. Never reparse a reconstructed string, scan outside payload or widen a tag's permitted expression grammar. Implement increment/decrement/break/continue/cycle as directStatement cases, including all parser modes, invalid forms, ordered operand/group captures, per-site identity and non-execution of inert content. Add focused tests covering valid and malformed cases and prove no change to the public product route yet. Reuse existing test/probe patterns, avoid inventing a second test framework. This is the first implementation tranche.

**SP03.2B — typed mixed block machine.** Replace the conditional-only direct assembly state with one typed frame kind/payload for conditional, capture, ifchanged, case, for and tablerow; owner identity, liquid parent, source bounds and legal branch/close rules are common. First migrate capture/ifchanged and close-state transitions while retaining if/unless controls. No generic untyped field bag or recursive fallback. Keep bounded depth and cancellation before publishing each completed node.

**SP03.3 — case and iteration.** Add case and loop headers to the same reader and assembly state. Transfer exact mode-specific and error-precedence rules from parseCaseOperand/parseCaseWhenHeader/parseForHeader/parseTableRowHeader. Preserve AST params and semantic renderer behavior. Compose nested families and multiline statements; validate no cross-owner close, discarded-body execution, callback expansion or resource accounting regression.

**SP03.4 — composition grammar.** Add include/render on the same bounded header reader. Preserve PartialBindings insertion order and existing isRender, reference expression, alias, with/for semantics; do not resolve or render at parse time. Compare literal/dynamic references, selected source identity, lazy vs eager/exact registry and inspection/dependency behavior. Verify both direct and nested partials via existing public contracts once integrated.

**SP03.5 — complete policy closure.** Close every row of the retained portable tag inventory, including full multiline liquid handling and previously admitted tags, and every existing approved bounded divergence. Port assignment-target and diagnostic rules; thread extensionProfile through source admission, expression and assembly; preserve closedSystemV1 system property syntax and standard-profile rejection. Preserve the existing semantic AST, mode-specific recoveries and exact source provenance. Define and review parseWork behavior; keep source, value and renderer limits unchanged. Check every known direct unsupported branch and classify it as removed for supported syntax, deliberate standard-language rejection, or out-of-scope test-only mechanism. No open in-scope unsupported route may reach production cutover.

**SP04 — integrate one production authority.** On the integration branch, move reusable native components under Sources/Liquid/Syntax/SourceOwned/ (exact filenames may follow existing responsibility boundaries). Establish a single internal compile entry receiving source, logical origin, syntaxMode, extensionProfile and limits. It calls native admission/framing, bounded assembly and validation, producing one immutable AST and the existing public template fields; no public toggles or unchecked AST constructors. Keep test-only checkpoints internal and out of the public interface. Do not move all Tools/SourceParser blindly into SwiftPM. Delete or isolate obsolete alternative parsing routes only after their callers and historical controls have a replacement. Adapt tests that import old Lexer/Parser/token internals to verify the same contract against the new authority; do not remove coverage to achieve a green build. Historical comparator tools can compile the baseline separately from the immutable Git object instead of linking a legacy production implementation.

### 4.1 Integration routing checklist

The following actual source entry points were inspected at the pre-cutover commit. This is the starting inventory; before removing old files, enumerate every production and tool reference by repository-wide search, not just these known public paths.

| Route | Current implementation | Required endpoint |
| --- | --- | --- |
| LiquidTemplate init (both profiles) | LiquidTemplate.swift:39–43 | Single source-owned compile route |
| LiquidEngine.compile, string render, report, inspection | LiquidEngine.swift:44,69,87,174,192,455,843–845 | Same compile route, no second parse |
| Exact registry source/parsed preparation | LiquidEngine.swift:664–718,790–810 | Source through route; existing parsed AST validation, exact spelling and slot provenance preserved |
| Lazy partials | Renderer+ControlFlow.swift:730 | Existing invocation-local cache/selection, same compile route on first use; no eager parsing or new callbacks |
| Dependency inspection, incl. CLI | LiquidDependencyInspection.swift:122–164,226–261 | Existing inspector over same AST and named-source identity |
| CLI render/validate/inspect and eager partials | LiquidCommand.swift:82,94 | Existing public template/engine calls |
| System rendering | LiquidEngine.swift:638–640; LiquidExtensionProfile.swift | Same route with explicit closedSystemV1 profile |
| Parsed templates | LiquidEngine.swift:478–495,715–718 | Reuse admitted AST and revalidate under current limits where contract requires; no reparsing |
| Lexer/Parser direct references | Old Parser.parseLiquidTag rewrites source and invokes Lexer/Parser internally | Remove this route; multiline statements use original owned spans in the single frame/assembly pipeline |

Preserve original-source root/partial identity semantics of API-I02, existing CLI exit categories, diagnostics bounds and report source extent policy; a newly available byte span is not automatically authority to change public diagnostics. Audit the full public surface, private helper callers, package target membership, tools/scripts/CI and tests. Ensure zero legacy parser construction/tokenization in production, no second frontend, no unsupported supported-tag route, clean source inventory, Sendable checks and one library plus one CLI product with zero root dependencies.

**Implementation-complete gate:** exact committed integration candidate; canonical production source route proven by call graph/target membership plus focused execution across root/partials/registry/CLI and both profiles; grammar inventory closed, no new unreviewed compatibility decisions, clean repo and updated architecture/provenance/change register. Do not pronounce the RC1 qualified here. The old parser is an external immutable oracle, not a runtime safety net.

## 5. Deferred qualification and release closure

Once SP04 is implementation-complete, freeze that exact commit/tree and resume the existing qualification program in SP05. Use pre-cutover source as the before oracle and pinned upstream evidence as the independent oracle; never regenerate expected outputs merely because the new parser differs. Keep actual raw and reviewed outcomes separate.

1. Re-run complete Native and Safety profiles on macOS ARM64, Linux x86_64 and Linux ARM64; verify raw sanitizer logs, full inventory and structured receipts. Re-run all affected retained SOEP controls, including ownership-negative witnesses, iterative depth/resource/cancellation, 1,566 comparisons, and existing conditional/recovery witnesses. Any earlier ARM64 result is baseline only.
2. Run the 1,098 Golden Liquid, 221 authored probes, 337 Ruby grammar and 376 date filter cases through the actual public production route. Keep exact source bytes, expected language errors, modes and typed domains. Run the pinned Ruby reference and the independent Shopify liquid-spec raw/reviewed profiles (5,112 expanded functional variants across the existing five selected suites; exclude timing/storefront suites as recorded). Retain all exclusions, known conflicts, new failures and case-by-case comparison; do not infer full compatibility from counts. Re-evaluate reviewed policy when a known conflict changes.
3. Qualify semantic AST, actual output bytes, error phase/family/message/coordinates, inspection/dependency results, callbacks, render counters and budget/cancellation against the old source on independently constructed contexts. No live double-rendering or executing arbitrary Ruby fixture expressions. Require explicit review of material accepted/rejected transitions. Test both profiles, public compile, report, CLI, eager/lazy/exact/parsed partials and independent consumers.
4. Commission controlled performance only after functional closure: existing performance/matched-performance and focused parser workloads; exact harness identities, matched inputs/output hashes and review of all latency/variance flags. No new performance claims until measured.
5. Remaining repository release gates: reference, simulator platforms, docs, installation, archive, release-evidence packaging and exact final source; actual release notes/CLI identity and updated conformance/architecture documentation. Follow RELEASING.md and preserve existing packaging contract. Final product commit changes require matching evidence, not relabelled prior receipts. Explicit owner publication request remains required.

## 6. Repository discipline

Keep the previous candidate and qualification branches immutable. This new integration branch contains the plan first, then directly reviewed code changes. No change to public release or main while developing; no dispatch, qualification policy weakening, new package product/dependency, sanitizer suppression or synthetic evidence. Keep implementation tests close to the code, the pinned corpora untouched and architecture adaptations recorded in ExtractionManifest.json. Update existing documentation and remove obsolete duplicated *implementation* only with a caller/reference audit; preserve historical documents and licenses. Do not invent a new orchestration subsystem or expand the release scope. A small compatible implementation is preferred to an elaborate parallel architecture.

**Next action:** SP03.2A, beginning with the owned header-operand seam and five leaf tags. No production routing until grammar/profile/diagnostic closure.
