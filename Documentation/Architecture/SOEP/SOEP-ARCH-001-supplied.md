# Swift-Liquid 3.0
## Source-Owned Event Parser — Architecture Specification

**Identifier:** SOEP-ARCH-001  
**Revision:** 0.1  
**Status:** Proposed architecture for adoption  
**Implementation baseline:** Swift 6.4, Swift language mode 6

## 1. Purpose

SOEP provides a portable, bounded and efficient source-to-semantic-AST frontend for Swift-Liquid.

It preserves the qualified source-ownership, expression-grammar and conditional-block contracts established in SP01–SP03.1 while reconsidering their physical execution and storage architecture.

The principal goals are predictable scanner work, efficient ordinary-text handling, low structural-event overhead, precise source provenance and extensible standard-tag grammar.

The existing evaluator, semantic AST, public APIs and dependency-free core remain authoritative.

## 2. Architectural invariants

**SOEP-01 — Source immutability.** The original admitted source remains immutable throughout parsing.

**SOEP-02 — Unique source authority.** Only the authoritative structural scanner may issue executable source ownership.

**SOEP-03 — Original coordinates.** All structural and grammar ranges refer to the original source identity and UTF-8 byte offsets.

**SOEP-04 — Protected regions.** Quoted values, raw regions and comments cannot acquire executable grammar authority through recovery.

**SOEP-05 — Bounded grammar.** A grammar reader may operate only within its explicitly admitted range.

**SOEP-06 — No-search recovery.** Recovery must not seek executable expressions beyond its recognized grammatical position.

**SOEP-07 — Current-frame ownership.** Branches and closing directives belong to the currently applicable open frame. No outward search for a convenient matching opener.

**SOEP-08 — Operational failures.** Cancellation and resource exhaustion remain terminal and distinct from language errors.

**SOEP-09 — Atomic publication boundary.** No usable executable template is published before required validation and the final cooperative cancellation checkpoint.

**SOEP-10 — Runtime conservation.** All accepted evaluator, capability, numeric, lookup, filter, scope and partial-resolution semantics remain unchanged.

## 3. Execution model

SOEP consists of two principal physical processing stages.

### Stage I — Structural scanning

Admit the original UTF-8 source and produce a compact, validated sequence of structural events.

Where practical, combine source indexing and structural scanning into one forward traversal.

### Stage II — Semantic assembly

Consume structural events, apply the appropriate expression or tag grammar within each owned payload, and construct the existing semantic AST through an explicit block stack.

The complete structural scan succeeds before semantic assembly begins.

This preserves the established framing-versus-grammar error precedence without requiring a streaming evaluator, a heavyweight intermediate syntax tree or a second executable parser.

Final AST validation and publication complete Stage II.

## 4. SourceBuffer

SourceBuffer is the immutable storage authority for one admitted source.

Its identity distinguishes separately registered sources even when their byte contents are equal.

The preferred implementation borrows contiguous UTF-8 from an owned Swift String using standard-library UTF8Span and Span facilities.

Where direct borrowing is unavailable or unsuitable, one canonical contiguous byte backing may be established.

The implementation must not require independent complete-source copies for scanner, grammar reader and assembler.

Source admission, materialization and any unavoidable source traversal remain explicitly accounted for.

Temporary memory views must not escape their owner's lifetime.

Persistent SourceSpan values contain checked source identity and offsets rather than borrowed memory addresses.

A persistent byte-backed value must explicitly retain an appropriate owning source representation.

## 5. Source coordinates

Source offsets are zero-based, half-open UTF-8 byte ranges.

Published endpoints must be valid source boundaries and must not split an encoded Unicode scalar.

Diagnostic coordinates retain the existing one-based line and scalar-column contract.

LF advances the line. CRLF advances the line once at LF; standalone CR retains its established semantics.

Tabs count according to the existing scalar-coordinate contract, not visual display width.

The structural traversal should collect line-start information without requiring an additional complete-source indexing pass.

Coordinates not needed during parsing may be derived on demand, provided that repeated location requests cannot cause unbounded repeated prefix scanning.

Exact source bytes are never normalized.

## 6. Structural scanner

The scanner recognizes source regions using explicit lexical states.

Its state model includes ordinary text, output markup, tag markup, quoted operands and the qualified opaque-region states.

The scanner retains the existing portable comment grammar and approved whitespace-control policies.

A structural marker search identifies only candidate marker positions. Ownership is determined by the authoritative scanner state.

Ordinary content is processed in contiguous runs rather than represented as per-character objects.

Structural scans advance monotonically except for narrowly bounded lookahead.

Every scanner transition must consume admitted input, emit a bounded structural event, advance a finite structural state or terminate.

Quoted values, raw content, nested comments and multiline Liquid statements preserve original-source ownership.

No synthetic templates or re-entry into document framing from protected data are permitted.

## 7. FrameTape

FrameTape is the single compact structural intermediate representation.

It is not a full lexical token stream, CST or semantic AST.

Each event describes an original-source construct using:

- Structural kind.
- Relevant lexical flags.
- Complete construct extent.
- Owned payload extent.
- Additional bounded structural facts where required.

Text, output frames, ordinary directives and protected regions have distinct event roles.

The outer extent, executable payload and effective text after whitespace trimming remain distinguishable.

FrameTape has one authoritative source identity. Compact internal event records may use source-relative offsets under that authority.

Only the scanner and its validated construction boundary may issue events.

The sealed tape cannot be mutated during semantic assembly.

Events must preserve the information needed for ownership audits without duplicating complete source contents.

The preferred experimental storage is a uniquely owned contiguous buffer using UniqueArray, with Array or ContiguousArray as measured alternatives.

The actual event layout must be selected through MemoryLayout and allocation measurements.

Offset narrowing requires an explicit checked source-domain decision.

## 8. Expression reader

Retain the accepted SP02 expression grammar and semantic projection.

An expression reader receives an owned payload range and a bounded borrowed view of the corresponding source.

It must not reconstruct a complete source string for each header or expression.

Temporary lexical processing is local to the admitted payload.

Avoid constructing an additional full-document token stream.

Retain exact literal bytes, numeric representations, structured access semantics, filter argument order, right-associated conditions and mode-specific recovery.

Storage adaptations may improve the reader's access patterns but may not silently change its grammar.

No new expression AST or evaluator redesign is required.

## 9. Standard-tag grammar

Standard tags use a closed, immutable typed dispatch mechanism.

A tag definition identifies:

- Exact recognized name.
- Header production.
- Structural role.
- Legal branch transitions.
- Permitted closing directive.
- Semantic AST projection.
- Applicable syntax-mode policy.

The scanner owns lexical source framing.

The tag grammar owns header interpretation.

The block assembler owns relationships between opening, branching and closing directives.

These responsibilities remain distinct even when implemented by closely cooperating functions.

No public custom-tag registration API is introduced in SOEP.

Future extension APIs must preserve the same ownership and resource contracts.

## 10. Direct block assembly

Maintain an explicit invocation-owned stack of active construction frames.

A frame retains its block kind, opening provenance, typed header, branch state and semantic child accumulators.

Construction state should be uniquely owned.

The preferred experimental stack is UniqueArray containing suitably designed noncopyable OpenBlock values.

Use borrowing and in-place mutation to avoid unnecessary copies of current-frame state.

Do not retain a borrowed reference across operations that may mutate or resize its owner.

When a block closes:

1. Verify the closing directive against the current frame.
2. Finalize the current branch.
3. Validate newly established semantic relationships.
4. Construct the completed semantic AST node.
5. Attach the completed node to its parent.

A completed subtree should not be reconstructed simply because an enclosing block continues.

Use the existing final AST child-storage representation where practical, avoiding unnecessary container conversions.

The final template remains compatible with existing renderer, inspection and dependency consumers.

## 11. Validation architecture

Each component validates the invariants it owns.

Downstream components reuse established source-bound facts but validate any new relationships they establish.

The scanner validates source framing and protected regions.

The grammar reader validates interpretation within its owned payload.

The block assembler validates legal structural transitions and semantic projection.

Final admission verifies the complete required template invariants before publication.

Removing demonstrably redundant checks is permitted only when an equivalent enforced invariant remains.

No unchecked ownership assertion may replace a required validation.

Do not remove final validation merely to obtain a favorable benchmark.

## 12. Swift 6.4 storage and ownership profile

Preferred facilities:

- Span and UTF8Span for borrowed immutable input.
- Noncopyable parser construction types.
- UniqueArray for temporary growing storage where supported and beneficial.
- Borrowing and in-place mutation of construction state.
- InlineArray for genuinely small fixed-size state and lookahead.
- Existing native Swift arrays for persistent AST children.

Optional, measurement-driven facilities:

- RigidArray for explicitly bounded runtime capacities.
- RawSpan safe loads for wider marker scanning.
- MutableSpan for temporary initialized mutable storage.
- Iterable for borrowing iteration.
- Ref and MutableRef for repeated scoped accesses.
- UniqueBox for measured large-state placement problems.
- withTemporaryAllocation for bounded scratch processing.

Do not require every facility.

Do not introduce a bespoke general-purpose allocator, unsafe arena, pointer-lifetime abstraction or persistent second AST.

Prefer stable Swift language and standard-library interfaces.

Custom lifetime annotations requiring experimental compiler features are not authorized as a production dependency.

Keep the public API independent of temporary parser storage choices.

## 13. Deployment and compatibility

Swift 6.4 compiler support must not be confused with availability on every supported operating-system runtime.

Verify each proposed facility on the exact Swift 6.4 toolchains and existing Apple deployment floors.

Qualify Linux ARM64 and the required Apple SDK compilation targets.

Where new storage facilities are unavailable, retain a safe internal storage alternative implementing the same semantic parser algorithm.

Do not silently raise deployment minima or introduce a new external package dependency.

A required platform or dependency change needs a separate architectural decision.

## 14. Resource contract

Maintain invocation-owned source, structural, grammar, recovery, depth and validation accounting.

Bulk operations may reduce the physical cost of accounting but may not reduce the logical obligations.

Charge bounded work before committing its corresponding progress.

Batching must preserve terminal exhaustion behavior and required cancellation checkpoints.

Recovery rollback never refunds consumed work.

Dynamic allocation remains subject to admitted counts and capacities.

Container growth, temporary allocations and final AST destruction must be considered in the resource analysis.

The target structural work model is:

O(N + F + H + A + R)

N is admitted source bytes, F is structural events, H is total executable-header processing, A is semantic AST construction and validation, and R is bounded recovery work.

This is a target requiring an implementation-specific counting argument. It excludes any uncharacterized library costs until those are explicitly assessed.

No universal time, heap, allocation or cancellation-latency guarantee follows from finite benchmarks.

## 15. Measurement architecture

Preserve the frozen production parser and the current experimental source as independent comparison inputs.

Measure four experimental variants:

- Current scan and current assembly.
- Fused scan and current assembly.
- Current scan and direct assembly.
- Fused scan and direct assembly.

Combine the architectural changes only when independently measured improvements justify doing so.

Measure total admitted source-to-AST execution with equivalent boundaries and complete required validation.

Instrumented diagnostic experiments remain separate from uninstrumented acceptance timing.

Record:

- Source-byte visits.
- Event count and storage.
- Header-processing work.
- Text materializations and copied bytes where observable.
- Frame creation and transitions.
- AST construction and validation visits.
- Allocation observations where genuinely measurable.
- Work charges and cancellation checkpoints.

Retain the original dense-comment witness and all current performance blockers.

Vary source size, marker density, block count and nesting depth independently.

Preserve calibrated process isolation, noise handling and existing materiality thresholds.

## 16. Acceptance

Adoption requires the original pathological-input improvement to remain conserved.

The independent-block and large-body blockers must clear the retained performance policy on macOS and Linux ARM64.

The architecture must preserve accepted framing, grammar, recovery, diagnostic, capability and numeric semantics.

All applicable ownership, Unicode, work-exhaustion and synchronized cancellation controls must pass.

The final combined candidate must undergo complete changed-source qualification.

The Linux sanitizer infrastructure obligations remain independently open until genuinely resolved.

No performance or safety waiver is implied by architectural adoption.

## 17. Scope

SOEP changes the physical parser execution architecture.

It does not authorize an evaluator rewrite, public custom-tag API, Jekyll migration, public parser tooling API, new numeric domain or production parser cutover.

The existing semantic AST is retained.

Rejected experimental architectures and original raw observations remain preserved.

Production selection and Swift-Liquid 3.0.0 publication require separate authorization.