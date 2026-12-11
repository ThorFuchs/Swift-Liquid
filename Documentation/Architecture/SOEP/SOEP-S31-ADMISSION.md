# SOEP-S3.1: bounded native source admission

Status: implementation candidate; S3 closure and SOEP-Q1 remain pending exact
source performance and qualification. This record adopts SOEP-D05 alongside
SOEP-D04. It does not change public limits, the `32*n+4096` internal work
capacity, the production parser, or the evaluator. Historical S3 evidence and
the 38-unit earlier-parser / 46-unit native witnesses remain unchanged.

## Source ownership and accounting

After limits validation and an initial cancellation check,
`SONativeSourceAdmission.admit` establishes an exact UTF-8 byte count for an
admitted source. It owns the same immutable `String` together with that count;
its initializer is private. The native invocation creates the existing
invocation-owned `SPBudget` from that count and passes the admission into
FrameTape and the native cursor. Neither downstream component recounts the
source. The existing source-copy, framing, expression, validation and
completion charges are unchanged. No second replenishable work budget exists.

For already contiguous UTF-8, the admission uses the available buffer's count
and compares it with `sourceBytes`; it neither traverses nor copies the bytes
in parser-owned admission code. The existing bounded, precharged contiguous
copy remains in the cursor. For other storage, admission iterates UTF-8 units
until the input ends or one unit beyond the public allowance demonstrates
excess. It checks `count == limit` before incrementing, so no `limit+1`
integer is formed in the implementation. For an admitted source it inspects
exactly `n` yielded units; for an oversized source it requests at most the
allowance plus one yielded unit, expressed mathematically without requiring
that value be representable as `Int`.

This preliminary discovery is covered by the applicable public source-byte
allowance and the one additional observation needed to establish overflow;
it precedes and does not reset or debit the source-derived work budget. Every
256 yielded admitted bytes it checks cancellation, and it checks again after
an admitted fallback finishes. The source copy continues to charge before
each at-most-256-byte chunk. For a contiguous source the subsequent cursor
checks cancellation before copying. Source-limit failure retains precedence
over a zero parser-work ceiling when cancellation has not been observed.

These are bounds on parser-owned buffer/count operations and yielded iterator
units. Swift may perform opaque string, bridging, storage or allocation work
inside an individual standard-library call or iterator step. This record
does not assert exact internal byte inspections, constant physical allocation,
or a universal CPU, time or cancellation-latency guarantee.

## Controls and conservation

The RED source `be4aa82d8c362dee1e95e350ceb30efe32ac9ec5` /
`6eb9fb2a9e2b50b6a27617872e6f86adfe07574a` retains the instrumented
qualification control before the implementation. Its baseline reported two
unrestricted source-length evaluations, including the original oversized
bridged string with `sourceBytes=1` and `workCeiling=0`, while preserving the
`sourceBytes` error and no AST. Instrumentation is applied only to disposable
source shadows; it is not part of the executable parser.

The extended shadow tests bound yielded units, including a forced-fallback
negative probe, at-limit and above-limit multibyte strings, `Int.max` source
allowance and synchronized cancellation after 256 yielded bytes. A separate
structural guard rejects an injected unrestricted source recount. The normal
uninstrumented candidate, historical work-vector comparison, native checks,
cross-platform performance measurements, and complete Q1 qualification
require their own retained receipts; none is inferred from the shadow controls.

The exact source and evidence identities, actual accounting vectors, any
operational failures, and remaining gates are supplied in the qualification
return. No release or merge is implied.
