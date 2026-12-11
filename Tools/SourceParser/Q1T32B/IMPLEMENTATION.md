# Q1-T32B iterative lookup correction

Status: localized implementation candidate. Candidate transfer and dispatch
remain on hold.

## Scope and preserved baseline

This change replaces only the recursive primary-expression lookup/range cycle
in `PrimaryExpression.swift`. The experimental frontend, public parser surface,
evaluator, semantic AST, grammar policy, resource formula, fixtures and package
dependencies are unchanged. Test-first evidence is committed before the
implementation:

- RED witness/control commit: `352b4e63e35c01ee558ed76b67ac01b853af0935`.
- Stored-witness probe commit: `b572acaa54b575e7037757a7808f36048ab20a95`.
- Exact sanitizer-command correction: `667c4ae75fc29c4a35077f40cf13efeee01d24d0`.
- Frozen combined candidate: `aa9f1890c83e157dd4b21002afda508faddfbe78`.
- T32A focused GREEN baseline: `fd7388c78a6332222d4b84b3c524ebe4a63222e0`.

The exact 390-byte witness is `depth-127.liquid`; its SHA-256 is
`39a0702c2061e3e503d062935a3e28db46ca7adb8c87881af04eabcd7cc227db`. The
T32A evidence package and original crash reports remain separate, unchanged
evidence.

## Recursive call-graph closure

Before this change the relevant cycle was:

`primary -> range -> primary` for both range endpoints, and
`primary -> identifierPrimary -> namedPrimary -> lookups -> primary` for a
bracket key. `lookups` also resumed property and bracket access after each
child returned. The range endpoint route therefore entered the same recursive
cycle.

`primary` and `namedPrimary` now enter `primaryMachine`. Its private typed
continuations are `bracket`, `rangeStart`, and `rangeEnd`; its current state is
one of `start`, `named`, `lookup`, or `completed`. Bracket and range children
are parsed by changing machine state and pushing invocation-owned array data.
The affected functions no longer call `primary` recursively, directly or
through `lookups`/`range`. Dot-property access remains a loop in `lookup`.
Expression parsing outside this localized cycle is unchanged; this does not
claim a whole-parser or whole-runtime stack guarantee.

## Continuation bound

Let `D` be the positive entry depth, at most the configured `nestingDepth`,
`R` the current remaining allowance, and `P` the number of pending
continuations. Initially `R = D` and `P = 0`. A bracket or range continuation
is pushed only after the existing `R > 1` admission check, while the child is
started with `R - 1`. Thus each descent preserves `P + R = D`. When a range's
left endpoint completes, its `rangeStart` entry is replaced by one `rangeEnd`
entry before the right endpoint is started, so the count does not increase.
When a bracket child completes, its entry is popped before its parent lookup
resumes. Therefore `P <= D - 1` while a child is active and the temporary
array is bounded by the admitted nesting policy. The explicit `P < D` guards
defend the append sites without changing an admitted path's charge or cursor
order. No capacity is reserved in advance.

The machine's native call stack does not grow with nested bracket keys or
range endpoints: those transitions are loop iterations and bounded array
operations. Term construction still checks the existing structural depth.
AST validation, subsequent consumers and teardown remain subject to their own
existing behavior and are exercised by the retained full-profile controls.

## Semantic and resource conservation contract

The state machine retains the original order of `skipSpace`, lookahead,
cursor advances, child parsing, delimiter checks, `access`, structural-depth
checks, range validation charges and expression-construction charges. A
continuation push/pop itself is not a logical parser-work charge. The exact
stored witness remains `[390, 389, 0, 769, 130, 1]` across lax, strict and
strict2; total 1,679 succeeds, while ceiling 1,678 terminates with
`limitExceeded("parseWork")` and publishes no AST.

The change preserves quoted values' no-bracket rule, strict2 bare-bracket
rejection, dynamic key parsing, range endpoint policy, `command` flags, exact
closing-delimiter ownership, cancellation checkpoints and syntax/operational
error separation. The stored-witness test walks its AST iteratively, so its
control does not add recursive test traversal.

## Qualification boundary

Receipts under `Artifacts/Q1-T32B/` keep raw RED and GREEN process results
separate. Full TSan, ASan, unoptimized Debug, Release, reviewed 42-row,
1,566-identity, 2,610 budget/checkpoint, 21 capacity, performance, Linux and
other inherited controls must be reported only from their actual source-bound
receipts. Passing local sanitizer profiles does not qualify candidate
transfer, remote admission, hosted dispatch, Linux leak attribution or release.
