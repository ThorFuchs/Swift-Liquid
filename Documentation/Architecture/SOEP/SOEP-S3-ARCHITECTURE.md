# SOEP-S3: architecture consolidation and accounting blocker

**Subsequent decision:** SOEP-S3.1 applies SOEP-D05 and closes the specific
source-admission blocker on the focused evidence described in
`SOEP-S31-CLOSURE.md`. The original S3 result below is retained as historical
evidence. Complete SOEP-Q1 qualification remains a separate gate.

Status: **SPECIFIC IMPLEMENTATION BLOCKER.** The Control Tower adopted SOEP-D04;
the S3 accounting-soundness exit gate has not passed. SOEP-Q1 is not started
under its specified prerequisite. This document does not modify the executable
parser, capacities, public API, pins or reference expectations.

## Accepted design and exact source

SOEP-ARCH-001 Revision 1.0, supplied text and ratification are retained in
`SOEP-ARCH-001-supplied.md` and `RATIFICATION.md`; this record consolidates the
development profile, not a production cutover. The native experimental source
is `b113e6c1d79cc3d2df022634567f783f5fcc5bba`, tree
`fd308d5dcf54949d564d995c8ac0bb4246984620`; the starting proof-only candidate
is `7b055dcf6ae1ebc1eac9ac7fb5209d76bdc8134d`, tree
`59feaae105c7a131e8612ef0fba4b209f0f7b2a4`.

Immutable original source, checked source identity/spans, full-width offsets,
fused native framing and source coordinates, array-backed sealed FrameTape,
and invocation-owned direct assembly feed the existing semantic AST and
evaluator. Framing completes and validates ownership before the assembly
entry; the template is returned only after required validation and the final
cooperative checkpoint. The experimental tools remain outside the package's
production parser; the legacy parser remains an independent oracle. There is
no authorized permanent production fallback or dual parser.

The accepted expression lineage, numeric-key correction, condition and
recovery baselines, SP03.1-R decisions and independently committed SP-D29 are
ancestors of the native executable. SP-D26 through SP-D28 remain bound to the
individual identities in `Documentation/Architecture/SourceParser/`;
`SOEP-SP-D29.md` retains the separate single-equals scope and raw-result change.
Qualified C2a `4da3a5d59296b5ecc9002f84883656e559e27879` is an ancestor;
the lexer, parser, template and shared validation files are byte-identical to
that commit in the executable baseline. Ancestry and source equality are not
substitutes for the outstanding complete combined qualification.

## SOEP-D04 adopted policy

The present internal work allowance remains `32*n+4096` with its existing
checked multiplication/addition and `Int.max` saturation on overflow. `n` is
original UTF-8 bytes. Universal sufficiency is not established, and no input
has been demonstrated to exceed the configured capacity. The resource proof
investigation RQ1–RQ4 is concluded by this decision; its scoped results,
including `W <= 23*n+6*Y+5`, remain historical evidence, not universal
capacity guarantees. For the 343-argument witness, `n=693`, `Y=1723`, actual
work is 3115, capacity is 26272, and the conservative bound is 26282. It
disproves the shortcut, not the actual capacity.

Valid syntax and operational admission are distinct. A `parseWork` exhaustion
must propagate through the existing `LiquidError.limitExceeded` family, not
become syntax recovery or a successful template; `CancellationError` retains
its identity. Public `LiquidLimits` fields/capacities stay unchanged. V2 and
capacity adjustment require a separate decision. This policy does not itself
establish that every parser-owned operation satisfies S3-B.

## Accounting audit and limits of the result

The source-bound `SOEP-RQ4-EXPRESSION-LEDGER.json` enumerates 48 grammar and
header debit sites and validates the three source hashes. Its audit, the RQ1
validator mapping and RQ3 prefix analysis establish the following *scoped*
coverage:

| Work family | Source-bound control or limitation |
| --- | --- |
| Source byte copying and native cursor | After source count and source-limit gate, each admitted chunk is charged before copying; structural cursor progress and marker checks have explicit charges. The count before that gate is the blocker below. |
| Framing, protected regions and line index | Marker/name/trim/statement loops advance bounded ranges or terminate; event and line entries receive debit. Failed work is not refunded. |
| Grammar and header | Token/advance, lookahead and alternatives have the recorded expression charges; recovery whitespace inspects a bounded 256-byte chunk before its debit. Closing header reparsing is separately charged. |
| Construction, condition and recovery validation | Parts, constructed expressions and condition visits have scoped prior/explicit debits; finite worklists consume parser-produced occurrence trees. The recovery prewalk is independently charged. |
| Final validator | RQ1 maps parser-produced node, expression, filter and branch occurrences to prior distinct construction charges; helpers and edges have the documented occurrence bounds. This is not a bound on Swift allocation, CPU or wall time. |
| Scalar-key hashing and coordinate helpers | Parser-created identifier bytes and argument occurrences are admitted first; `ScalarKey.hash` and equality can revisit names during dictionary operations, and coordinate lookup uses binary search plus at most 255 bytes of column-prefix work. Their opaque container/stdlib costs are not direct meter increments or universal latency guarantees. |

The six-phase meter is invocation-owned; `SOExpressionReader` moves the meter
forward on normal and error paths, rather than resetting a sub-budget. The
scanner and assembler operate on a source-bound sealed tape, and rejection
before complete final validation does not yield a template. Existing
cancellation checks and the post-final-checkpoint race remain as documented.
These observations do not close the missing pre-admission case below.

## S3-ACCOUNT-01 — Source length counted before admission and budget

`SONativeInvocation.init` evaluates `text.utf8.count` to construct `SPBudget`
(`Tools/SourceParser/DirectAssembly.swift:101`). `SONativeCursor.init` evaluates
the count again before checking `limits.sourceBytes` and before any source
debit (`Tools/SourceParser/SourceParser.swift:264–266`). These are two
source-level evaluations; compiler optimization may affect the number of
physical calls. No prior invocation work debit or source-byte admission bounds
the first evaluation. Swift's actual UTF-8 counting and bridging internals are
opaque to this meter, and there is no claimed cancellation polling inside an
individual count. The fact that the subsequent byte-copy path is precharged
does not account retroactively for those evaluations.

The focused probe passed a non-contiguous bridged macOS string of 2,621,440
UTF-8 bytes with `sourceBytes=1` and `workCeiling=0`. The parser returned the
correct `limitExceeded("sourceBytes")`, emitted zero meter checkpoints and
published no AST. The same source path exists on Linux; the tested Linux
bridges reported contiguous storage. This demonstrates the pre-admission path
and correct error outcome, not a capacity overrun, unexpected callback,
specific internal byte-inspection count, or cancellation failure.

Supplementary uncalibrated macOS observations show the non-contiguous bridged
case's count and rejected admission getting slower with the tested input
sizes. The selected Swift SDK interface has a separate `_foreignCount()` path
for non-fast UTF-8 storage. Neither the finite timings nor the public
contiguity probe prove that a particular number of bytes was inspected, nor a
universal asymptotic or latency bound. They do show why this cannot be silently
classified as a fixed-cost operation. The gate requires every potentially
repeating parser operation to be directly metered or bounded by previously
admitted work, and that coverage is not established for these evaluations.

**Narrow correction proposal for review, not implemented:** design an
invocation-owned, bounded pre-admission counting path which limits inspection
relative to the existing public source-byte limit, accounts for its work, and
preserves the current source-limit versus `parseWork` and cancellation error
precedence. Establish exact behavior for non-contiguous strings, source-limit
boundaries, integer overflow and cancellation before/during/after counting.
Do not blindly debit the existing budget before the source-limit decision:
that could turn an existing `sourceBytes` failure into a `parseWork` failure.
This proposal requires implementation and qualification under a separate
review; it does not authorize an extra capacity, new public limit or broad
parser redesign.

## S3 controls and remaining qualification

Focused exact/one-below work ceilings, source-limit precedence, small checked
capacity boundaries, a bounded overflow probe, `CancellationError` propagation
and a failed-parse/positive-render host callback pair were run on macOS and
Linux ARM64. The strict2 native historical witness remains 46; 38 is retained
as the earlier-parser historical observation. Overflow saturation for all
machine-size values is established by source review, not by exhausting an
`Int.max` budget. The focused controls are not full Q1 qualification.

S3 cannot claim complete accounting coverage while S3-ACCOUNT-01 is open.
Consequently the Q1 corpus, native/sanitizer and full performance qualification
is not claimed or started as the next milestone. In particular, historical
raw/reviewed outcomes, the five nonzero control dispositions, 150 platform
differences, Linux leak attribution and compatible TSan worker issue remain
separate retained evidence/obligations. There is no sanitizer or performance
waiver, merge, parser cutover or release.
