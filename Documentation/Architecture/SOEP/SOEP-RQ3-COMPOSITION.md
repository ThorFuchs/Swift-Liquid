# SOEP-RQ3: prefix-aware composition reductions

Status: partial; the capacity formula remains unproved. This analysis covers
the experimental native framing/direct-assembly path at executable commit
`b113e6c1d79cc3d2df022634567f783f5fcc5bba` and its current grammar. It is not a
proposal to change the parser, budget, public limits or allowed grammar. The
RQ1, RQ1.1 and RQ2 records and their assumptions remain part of this argument.
All counts are mathematical nonnegative integers and count logical charges,
not machine instructions, allocations, String operations or elapsed time.

## Prefix model and a condition bound

Consider any single invocation prefix, ending at success or any propagated
error, exhaustion or cancellation. Let `n` be the original byte count and `Y`
the successfully debited expression-phase units. Let `C` be the successfully
debited `validateConditionWork` visits, including the prefix of a failed
validation and parsed conditions discarded after an `else`.

For every visited condition expression occurrence, the same reader previously
made a distinct expression-phase construction debit. Literal/variable and
synthetic null nodes use `make`; dot properties use a distinct `make` for the
literal key; range, access, comparison, unknown-condition and each logical
binary node have their own construction debit. `condition()` combines each
previous term once; its AST is passed to `validateConditionWork` once by
`directCondition`. A discarded `elsif` is parsed and validated once, then
discarded; its charges do not disappear. No supported condition builder shares
one constructed occurrence into two tree positions. If traversal terminates
partway through, visited occurrences are a subset of those constructed. Thus

```
C <= Y.                                               (C1)
```

This does not use a successful final AST or a successful V1 budget run. A
future grammar that duplicates expression occurrences, calls this validator
twice on one tree, or adds an uncharged synthetic node must be re-reviewed.
The proof concerns debited work: a budget step which throws before debit is not
counted. Diagnostic hooks invoked before `step` can count an attempted step;
do not equate that attempted count with a successful debit on an exhaustion
probe.

## Native framing: record and rescan credits

Let `Jc` be framing event records whose creation debit has succeeded, including
placeholder records on an unsuccessful prefix; sealed/validated records `J`
are at most `Jc`. Let `X` be non-cursor framing debits, as in RQ1.1.

Every event creation in `FrameTape.swift` has a distinct source-byte anchor:
the opener for an outer or nested directive, the first byte of a nonempty text
run, the first non-space name/`#` byte of a liquid statement/comment line, or
the opening quote byte for a quoted child. Parent openers are outside their
liquid body; quote anchors follow the statement name. An outer tag's quoted
events and a liquid line's quoted events use mutually exclusive scanner paths.
Within a protected region, nested directive openers and quote openers are
distinct; a nested close updates a placeholder rather than creating another
event. A liquid close-comment line similarly completes a placeholder. Distinct
top-level frames/text runs and distinct statement lines do not share anchors.
For a prefix which fails immediately after a successful creation debit but
before append, use that attempted record's already identified anchor. Hence

```
J <= Jc <= n.                                         (F1)
```

The following conservative rescan accounting covers successful and
unsuccessful native framing prefixes. It deliberately permits overlap between
different rows instead of treating overlapping source spans as disjoint.

| Non-cursor family | Bound | Reason |
| --- | ---: | --- |
| `directiveName` whitespace/name | `4*n` | Charge each of four possible contexts separately: outer directives, opaque directives, liquid line-start recognition, liquid statement recognition. Within a context, candidates advance between disjoint whitespace/name intervals; an ASCII opener/newline is not inside one interval. |
| `visible` left/right trim | `2*n` | Allow two passes over each original byte, even where a raw body or text run is trimmed at both ends. Successive text runs and raw bodies have disjoint ownership. |
| doc opening whitespace | `n` | One forward pass through each disjoint doc header. |
| liquid statement line scan | `n` | Original-source liquid bodies are disjoint, and the next line starts after the preceding scanned line/newline. |
| blank liquid line whitespace | `n` | One pass inside disjoint statement lines. |
| event-creation debit | `n` | F1. |

Therefore `X <= 10*n`. The main cursor's byte debit, marker debit, line-index
debit and event-validation debit are separate and must not be added again to
this table. Unsuccessful scans only take prefixes of the intervals listed;
no rollback refunds a debit. The count excludes uncharged byte inspections,
Unicode operations and construction of `String` values. It is a logical charge
bound, not an allocation or execution-time bound.

## Other validation work

Let `P` be the number of part-loop charges in an invocation prefix, and `Z`
the RQ1.1 residual validation debits, excluding line indexing, event
validation, part-loop work, `C` and the conditional/recovery prewalk.

* Conditional open/branch/close debits are at most `P` because a part takes
  at most one transition.
* Appends while a block is active are at most `2*P`: each part can yield at
  most one node, and each separately counted liquid parent can cause at most
  one additional liquid wrapper append.
* Expression depth checks before range/access/comparison/logical construction
  are at most `Y+1`: normally each is paired with the subsequent distinct
  construction debit; one terminal failure may stop before that debit.
* A completed recovery's single validation debit is paid by a prior expression
  construction debit. Digit-leading recovery performs the debit immediately
  before its `make`; a terminal interruption can leave at most one unpaired
  recovery debit. Thus this family is at most `Y+1` conservatively, without
  assuming its expression credits are disjoint from the preceding row.
* Validation-phase whitespace and remaining-byte scans of an inert closing
  suffix total at most `n`. Each current-frame close has one owned suffix;
  closing suffixes in separate frames/statement lines do not overlap. The
  subsequent `tagParts` scan is charged to expression work, not this row.

It follows for every prefix that

```
Z <= 3*P + 2*Y + n + 2.                              (V1)
```

The bound deliberately uses `Y` twice for different validation families; it
does not claim those debits are the same work. If the part loop has not begun,
all part-driven terms are zero. If failure precedes final AST construction,
the final conditional/recovery prewalk is zero; if that traversal begins and
then fails, its charged prefix is bounded by the complete parser-produced
tree's `2*(N+E)-1` occurrence expression from RQ1.1.

## What this does and does not derive

Combining the RQ2 partition with C1, F1, `P <= Jc`, `X <= 10*n`, and V1 gives
the following loose prefix bound, with two independently unpaired terminal
checks allowed:

```
W <= 23*n + 6*Y + 5.                                  (R3)
```

The arithmetic intentionally overcounts rather than cancel overlapping
credits. R3 removes the framing/event, condition and residual-validation
variables, but **is not a capacity formula**: `Y` is known only after the
expression work, so using it to set the initial capacity would be circular or
require an unauthorized preliminary parse. It does not show the current
`32*n+4096` policy sufficient or insufficient. To derive a non-circular affine
envelope, the remaining task is an independently established
`Y <= a*n+b` for every mode and unsuccessful prefix. Then R3 entails
`W <= (23+6*a)*n+(5+6*b)`, using checked arithmetic. This conditional algebra
is not an asserted value of `a` or `b`, and does not authorize a new capacity.

The exact remaining expression obligation includes all readers across distinct
owned payloads, the twice-read closing tag name, character advances and
bounded helper lookahead, the lax digit-leading alternative even when it
falls back, terminal strict trailing scans, nested bracket/range recursion,
wide filters and duplicate named arguments. Parts and liquid statement payloads
have different parent relationships, so summing their extents without a
per-byte overlap proof would not establish `a`. Also account for the final
failed token and validation before a construction debit. No finite population
of passing examples can substitute for this bound.

One composition step is already available without looking at the budget. Let
`m_i` be the owned expression range passed to the `i`th native expression or
condition reader, whether that reader succeeds or fails. The direct assembler
visits each part once. An output part starts at most one reader; an `if`,
`unless` or `elsif` part starts at most one condition reader; `assign` and
`echo` start at most one expression reader. The liquid parent starts no reader;
its separately framed statement-line parts have pairwise disjoint source
ranges. Other executable top-level frame bodies are disjoint, and the framing
contract forbids nested executable frames inside those bodies. Consequently
`sum(m_i) <= n`, including a terminal reader. The closing-directive
`tagParts` reparse is outside these reader ranges and must be charged
separately. This reduces the missing reader proof to a per-reader bound that
includes the mode-specific failed lookahead and terminal scan, plus an
independent bound for tag-header and other non-reader expression charges.
It does not itself bound the number of logical helper calls within one range.

An initial executable capacity must depend only on quantities available
before the corresponding work, such as source byte count and already validated
public limits. Source-byte limit is configurable beyond the default and depth
is at most 128. A possible future affine capacity must use checked arithmetic
and explicitly define overflow behavior; saturating to `Int.max` is not a
mathematical proof for a bound larger than `Int.max`. No implementation,
policy increase or timing waiver is authorized by this record.
