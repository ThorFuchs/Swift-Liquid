# SOEP-RQ2: derived-profile decision package

Status: **C — residual proof limitation; bounded operational policy proposed.**
SOEP-S3 remains on hold. This is a specification and diagnostic-evidence
increment, not an implementation or approval of a new capacity. The executable
parser remains `b113e6c1d79cc3d2df022634567f783f5fcc5bba`, tree
`fd308d5dcf54949d564d995c8ac0bb4246984620`; the starting documentation tree is
`c280fbb35e60d71f0ebac87ff94bc7cfc42f0e3c` /
`9228a00d3bdd83a1538ed2b09354eb32d3194220`.

## Preserved authority and scope

The definitions, call-site partition and assumptions in
`SOEP-RQ11-COMPOSITION.md` remain authoritative. They cover the native sealed
tape and direct assembler and currently admitted productions, not future tags,
arbitrary ASTs, other frontends, or Swift library internals. No predecessor
observation is relabelled. The `32*n+4096` policy remains provisional; its
unproved sufficiency is not a counterexample. There is no proof here that a
valid input needs more than that allowance.

## A further non-circular reduction

Let `Y` be **all** expression-phase units, including distinct expression-node
construction and filter-stage charges. The RQ1 final-tree mapping gives
`N+E+F+B-1 <= P+K+D`, with `K+D <= Y`. Since `F,B >= 0`,
`N+E-1 <= P+Y`. This is a source-level relation for completed parser-origin
trees, not an assumption that the current capacity allowed the parse. It uses
the previously established final-occurrence mapping, not the unproved
discarded-occurrence extension in the illustrative RQ1.1 V2 proposal.

When `I=1`, the separately charged prewalk is
`2*(N+E)-1 <= 2*(P+Y)+1`; when `I=0`, zero is below the same bound.
Consequently, including this *distinct* charged prewalk, the retained RQ1.1
partition implies

```
W <= 5*n+3 + J + 3*P + C + X + 3*Y + Z.
```

Here `C` is the RQ1.1 condition-prevalidation count, including discarded
conditions; it is not the expression-constructor count named `C` in RQ1.
The extra `2*Y` pays for prewalk obligations; it is not a second accounting
charge in the implementation. On the native tape each part is attached once to
a different event when that event is created or completed; a liquid parent and
each statement have distinct event indices, and protected child events need not
have parts. Thus `P <= J`, yielding the coarser reduction

```
W <= 5*n+3 + 4*J + C + X + 3*Y + Z.                 (R2)
```

The successful-tree derivation does not establish a bound for an unsuccessful
construction prefix. In particular, it does not bound discarded `C` or
speculative `Y` from the final tree. For those prefixes, charge retention and
the bounded progress arguments in RQ1.1 apply, but a joint numerical envelope
still needs a construction-occurrence accounting proof. Cancellation,
operational errors and exhaustion can end the prefix sooner; they cannot be
treated as successful parse evidence.

## Precise remaining proof obligation

An affine V2 envelope needs source-derived constants `j,c,x,y,z,k` satisfying
`4*J+C+X+3*Y+Z <= k*n+b` for *every* admitted composition and applicable failure
prefix, independently of V1 success. The following overlapping families have
not been assigned compatible byte/record credits:

1. `X`, `J`: liquid-parent framing and line-owned statement/quote creation,
   including line-start `directiveName`, plus opaque-name lookahead and trim.
2. `Y`: repeated tag-header visits, the second closing-tag `tagParts`, nested
   access parsing, mode-specific lookahead, and recovery including discarded
   alternatives; a consumed-byte credit must allow all actual revisits.
3. `C`, `Z`: condition validation for parsed-but-discarded branches, branch
   transitions and append/depth/recovery checks, along with expression and
   statement construction. The final tree alone does not bound discarded work.

The 32-row RQ1.1 ledger retains the per-production local and open statuses;
`SOEP-RQ2-OBLIGATIONS.json` ties the open families to the actual derivation
and required proof. No coefficient has been filled in by assumption. A large
measured margin below V1 or a generous guessed multiplier is not a proof.
The previously illustrative `736*n+94231` expression applies only to sources
already known to complete under V1 and is not an independent V2 capacity.

## Smallest viable V2 design, not implemented

Use the existing one invocation-owned meter and its six phase categories. One
unit remains one existing admitted logical charge, unless a separately reviewed
model versions a charge. Distinguish source, framing, markers, expression,
validation and completion for reporting only; they cannot reset or replenish
the total. Keep chunk pre-admission, checked subtraction, terminal exhaustion,
no recovery refund and the existing checkpoint and error precedence. Reject
overflow in a future proposed envelope rather than wrapping. If an overflow
policy instead uses saturation, that must receive explicit review: saturation
does not prove a mathematical bound fits a machine integer.

For the currently admitted parser-origin final AST, RQ1 already establishes
amortized validation coverage by distinct earlier part, expression-construction
and filter-stage charges. Those charges are the static validation reservation:
do not debit the final validator again and do not allocate reservation objects.
The validator must retain every check, error and final cancellation boundary.
Discarded construction retains its work, with no credit refund. An additional
reservation is required only if a future admitted production cannot map an
occurrence or relationship to a distinct prior construction charge; specify
its construction site and prepaid validator obligation before admission.
Unspent reservation expires on failed or discarded work; it is never returned
to the meter. No current new validator reservation is justified by RQ1 alone.

Implementation after a separate decision could retain the hot path unchanged
if the adopted envelope fits the current accounting and overflow policy. A
capacity calculation change would be one checked calculation per invocation;
additional per-byte/per-node updates are not required by this design. If a new
uncovered production needs a reservation, its construction-site debit and its
hot-path cost must be measured and regression-tested. These are design
estimates, not timing results. The source-owned frontend is experimental and
its work meter is not a public `LiquidLimits` feature.

## Proposed bounded operational policy

Until a source-derived envelope is accepted, keep the current formula and
public source/nesting limits exactly as implemented. An invocation may stop
with `limitExceeded("parseWork")`; do not classify that as a syntax error,
reference match, valid-source rejection proof, or a successful parse. Record
the source identity, mode, public limits, phase and actual failure separately;
do not retry with a larger ceiling or change the default under this decision.
Treat capacity adequacy for an untested supported source as unresolved, and
require a separate decision for any new policy or allowance. This finite
operational boundary is not a promise that every valid source under public
source/nesting limits completes, nor a CPU, memory, or elapsed-time guarantee.

The checked current calculation saturates at `Int.max` if `32*n+4096` is not
representable. Public `sourceBytes` is positive but is not capped to the
default 1 MiB; nesting depth is independently bounded at 128. Therefore do not
restrict the mathematical proof to the default profile or equate saturating
with a proven sufficient finite envelope. Source admission itself requires
actual representable storage and can fail independently of the meter.

## Required decision and qualification

Control Tower may authorize a bounded proof or a specific profile and capacity
only after the missing overlap accounting is derived. Any executable change
needs RED/GREEN accounting, per-identity semantic and resource comparisons,
no-partial-publication and synchronized cancellation controls, both-platform
native and applicable sanitizer/documentation/consumer qualification, and the
retained calibrated matched performance policy. Existing Linux leak attribution
and compatible TSan worker obligations remain open. No full-reference,
sanitizer, benchmark, or release qualification is implied by these diagnostic
controls.
