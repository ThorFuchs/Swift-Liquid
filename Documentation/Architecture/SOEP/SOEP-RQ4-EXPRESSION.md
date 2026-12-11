# SOEP-RQ4: expression-work decision packet

Status: **D — a specific composition bound remains open. RESOURCE POLICY
DECISION REQUIRED.** This is the final planned universal-capacity proof wave
for this architecture. The current native experimental parser and its
`32*n+4096` allowance are unchanged. No input has been shown to exceed that
allowance. This document does not approve any new capacity or parser change.

The exact executable is `b113e6c1d79cc3d2df022634567f783f5fcc5bba`, tree
`fd308d5dcf54949d564d995c8ac0bb4246984620`; the retained RQ3 proof baseline
is `3769af2b1c843a6caae854e3928786a1261ed1fe`, tree
`f16b39122659595e488e031f04ad66d8b6cbcac7`. The local results below are
source-derived logical-charge observations, not CPU, allocation, elapsed-time
or whole-parser guarantees. RQ3's `W <= 23*n+6*Y+5` remains a valid,
conservative symbolic inequality under its stated scope and assumptions.

## The proposed shortcut is actually false

For integer `k >= 1`, consider the exact UTF-8 source

```
{{x|f:1,1,...,1}}
```

with `k` numeric arguments and exactly `k-1` commas, no spaces. The spelling
of `f` is immaterial to parsing; this is a parser observation, not a claim that
an unregistered filter successfully renders. The native source consumes:

```
n = 2*k + 7
Y = 5*k + 8
W = 9*k + 28
capacity = 64*k + 4320
```

For `Y`: the base variable costs three units; the pipe, filter name and colon
cost four; each argument costs a list debit, numeric-token debit, digit advance
and literal construction, with one comma advance except after the last; the
filter descriptor and filtered-expression wrapper each cost one. No digit-root
speculation applies because the root is `x`. The successful whole-template
work vector is `[n, n+1, 1, Y, 3, 1]`: one frame/event and one part, no
conditional or recovery prewalk. The fixed units are included in `W` above.

Thus the suggested sufficient condition has difference

```
6*Y - (9*n + 4091) = 12*k - 4106.
```

At `k=343`, `n=693`, `Y=1723`, and the left side exceeds the right by 10.
The actual logical work is only 3115, below the unchanged capacity 26272 by
23157. The bound's sufficient condition is therefore **false even for an
accepted parse**, without demonstrating a capacity counterexample. Retained
maximum-width evidence also has `k=524284`, `n=1048575`, `Y=2621428` and
`W=4718584`; it completed below the exact capacity `33,558,496`, with a
margin of `28,839,912`.

For the distinct stage family `{{x|f|f...}}`, `k >= 1`, the corresponding
values are `n=2*k+5`, `Y=4*k+4` and `W=8*k+20`; the shortcut also fails for
`k >= 686`. Both witnesses demonstrate why multiplying *all* expression work
by six is too coarse, not that those parser inputs exceed the budget.

## A tighter joint special case

For a **successful** native invocation with no conditional and no recovery,
the conditional validation `C` and the conditional/recovery prewalk are
absent. There are no conditional transition or in-block append debits and no
inert conditional-closing suffix. Remaining grammar validation debits for
range/access construction are paired with distinct expression construction
debits, so `Z <= Y`. Combining RQ1.1's disjoint partition, `J,P <= n`, and
RQ3's `X <= 10*n` gives

```
W <= 17*n + 2*Y + 2.                                 (R4-special)
```

This is a tighter *mathematical estimate*, not a meter change. Its hypothesis
is essential; it is not a bound for conditionals, successful recovery, or
arbitrary failed prefixes. In particular, filter descriptor charges in a
plain pipeline do not force the final conditional/recovery prewalk. The two
exact families above are stronger special-case results than R4-special.

## Operations, ownership and local composition

`SOEP-RQ4-EXPRESSION-LEDGER.json` enumerates the exact charged source sites,
including validation charges and the shared header helpers; its companion
validator rejects source drift or omitted charged sites. It is an inventory,
not an automated proof. The actual native entry points are `directExpression`
for output, assignment and echo and `directCondition` for `if`, `unless` and
`elsif`. The liquid parent invokes no reader; its line statements do. One
part invokes at most one reader, and source-owned ranges are disjoint, so
`sum(m_i) <= n`. Even an empty output reader has an enclosing nonempty frame;
the reader invocation count is bounded by the number of executable parts,
which RQ3 bounds by `n`. A terminal failure prevents later reader calls.

| Production or transition | Source-derived local work and progress |
| --- | --- |
| Identifier, number, quoted literal | Reader cursor advances at most the owned range length in total; each token adds one token debit and one `make` debit. Numeric optional `following` and failure classification are separate constant lookahead. Quotes do not reinterpret contents. |
| Dot/bracket access and range | Dot/bracket and range delimiters advance the cursor; each access/range produces a distinct expression debit and validation debit. Bracket/range recursion consumes a delimiter before descending and is subject to the existing nesting bound. Parent and child use the same monotonic reader cursor. |
| Filter pipeline | Each stage consumes a pipe and a nonempty name, then debits a descriptor; a nonempty pipeline debits one wrapper. Positional/named argument iterations debit once and consume a primary or end in a terminal failure. A comma advances before another argument. Replaced named arguments do not refund charges. |
| Conditions | A condition calls `comparison` for its first term and once after each consumed logical word; a comparison parses a left operand and at most one right operand. `and`/`or` trees are constructed in reverse with one expression and validation debit per saved operator. Unknown operators are constrained to their current owned position. |
| Fixed lookahead | `following` costs one debit; `atLogicalWord` costs at most six; `consumeWord` at most the fixed word length (at most eight for `contains`), plus charged advances when it matches. Strict `contains` operand recognition inspects at most eight charged bytes per call. Call frequency must also be bounded. |
| Digit-root alternative | Invoked at most once in an eligible lax output reader. It scans an owned suffix with explicit debits; if it rejects, ordinary primary parsing follows and prior debits remain consumed. The prior successful local bound is retained; the rejected path also needs its inspection plus later cursor work included. |
| Other recovery | Standalone exclamation and empty-call recovery occur at the current suffix, have finite fixed transitions and a forward whitespace scan. `skipRecoveryWhitespace` charges each consumed byte and at most one terminating inspection, in chunks no larger than 256. No consumed work is refunded. |
| Strict trailing diagnostics | At most one terminal strict trailing scan per reader; its index progresses to the range end or returns. A charged byte iteration and optional following-byte inspection give at most twice its remaining length. It does not construct an executable suffix. |
| Tag headers | `tagParts` charges each skipped whitespace/name byte. `assign` separately consumes its own identifier/whitespace and one separator debit. A matched close calls `tagParts` a second time before its inert suffix validation; do not silently count that reparse as part of the reader range. |

The main reader cursor never rolls backward. Sequential disjoint payloads add;
mode alternatives take the actually executed branch, except that the digit
lookahead may be followed by regular parsing and both costs count. Lists add
per consumed separator/item; nested accesses share a monotonic cursor rather
than restart at a parent; failure ends the invocation prefix. All modes and
terminal cases still require a common per-source accounting of helper-call
frequencies, fixed per-reader overhead, closing-header reparses, and
construction/validation occurrences. The source ledger marks that remaining
composition explicitly rather than inserting a guessed coefficient.

For native assembly, the **non-reader expression-phase** header charges have
a separate bound `H <= 2*n`, including unsuccessful prefixes. The first
`tagParts` scan charges each leading-space/name byte once; for an `assign`,
its later space/name/space scans and separator debit are in the disjoint
remainder of that same statement. Thus first header scans and assignment
prefixes together charge at most one unit per byte of their pairwise disjoint
top-level tag or liquid statement-line ranges. A matched conditional close
alone invokes `tagParts` a second time; all such second header ranges are
disjoint from each other, adding at most another `n`. Liquid parent parts do
not invoke `tagParts`; neither its statement children nor output frames cause
a nested replay of that parent's header. A closing suffix's validation-phase
scan belongs to `Z`, not `H`. This bound counts only the native paths; the
other `statement` implementation's assignment debit is not invoked here.

If reader work is `Y_i`, this gives `Y = H + sum(Y_i)`, `sum(m_i) <= n`, and
reader count `r <= n`. A future independently established per-reader bound
`Y_i <= a*m_i+b` would imply `Y <= (2+a+b)*n` and hence, by RQ3,
`W <= (35+6*a+6*b)*n+5`. This is a deliberately loose *conditional*
derivation; no numerical `a` or `b` has been established and it is not an
authorized or demonstrated sufficient capacity. It is not evidence that the
existing `32*n+4096` fails.

## Decision boundary

The strongest general source-derived result retained here is RQ3's
`W <= 23*n+6*Y+5`, plus `sum(m_i) <= n` and the local limits above. It is not a
non-circular numerical envelope: the number of logical helper invocations has
not been jointly assigned to source credits. The exact unresolved rule is a
per-reader `Y_i <= a*m_i+b`, including unsuccessful alternatives and one
terminal failure. `n`, source and nesting limits are available at admission;
`Y` is not. The documented finite controls are corroboration only. The current
formula is neither proved sufficient nor shown insufficient.

The smallest V2 option remains the single invocation-owned ledger in RQ2,
with prior construction charges amortizing the final validator and no
separate replenishable budgets or recovery refunds. No justified numeric V2
capacity is yet available, and no new per-node reservation is established as
necessary. A practical bounded operational policy is to keep the current
source, nesting and parse-work limits; classify an actual `parseWork`
exhaustion separately from syntax validity and reference mismatch; never
publish a partial AST or retry with an increased ceiling under this decision;
and require a separate Control Tower decision before any capacity change. This
policy does not promise that every syntactically valid source under public
limits completes. Checked arithmetic and the current `Int.max` saturation
remain as implemented; saturation is not proof of mathematical sufficiency.

Any later implementation or profile decision needs its own semantic,
cancellation, no-publication, performance and platform qualification. Existing
sanitizer obligations, raw reference failures, predecessor evidence and the
SOEP-S3 hold remain unchanged.
