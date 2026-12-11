# ParseWorkProfileV2: decision proposal, not implemented

Status: proposal only. The existing native `32*n+4096` policy remains unchanged and provisional. This proposal is not an authorized capacity, a claim of universal sufficiency, or permission to change public limits.

## Single ledger and distinct obligations

A possible versioned V2 could retain **one invocation-owned total budget**, charging source admission, structural scanning, marker checks, framing, grammar/lookahead, recovery and semantic construction as explicit phase-weighted logical work. An initial illustrative phase weight is one unit per already charged V1 unit; this is a comparison baseline, not a finding that every physical CPU or allocation cost is one unit. No independent resettable phase sub-budgets are permitted. Failed alternatives, replaced named arguments and discarded branch work remain consumed; no rollback refunds work.

A checked construction-time reservation could cover the later final validator without charging the same reserved validation action again at validation time. For a *parser-produced occurrence*, an intentionally conservative **illustrative** reservation schedule is:

| Distinct future logical obligation | Illustrative reserved units |
| --- | ---: |
| Template-node visit, depth/checkpoint and fixed helper dispatch | 8 per occurrence |
| Expression-node visit, depth/checkpoint and fixed dispatch | 8 per occurrence |
| Template-child or template-to-expression-root edge: projection, edge checkpoint and insertion; expression-child edge: projection and insertion | 8 per occurrence |
| Stored branch descriptor, including empty branch enumeration | 6 per occurrence |
| Filter descriptor, including empty-argument enumeration | 6 per occurrence |
| Positional or named argument-loop/check overhead, separate from its edge reservation | 6 per occurrence |
| Final cooperative validation check | 1 per invocation |

These weights are deliberately loose and illustrative. An edge reservation covers its edge obligations once; the argument unit is only for the distinct argument-loop/check operation, and a final traversal must consume the corresponding prepaid credit rather than debit it again. The edge checkpoint applies only to template-child and template-root loops; filter-argument checkpoints belong exclusively to their separate argument-loop reservation. The fixed node/descriptor weights account for the identified logical helper and worklist categories, not a bound on Swift's internal array allocations, Unicode work or wall time. Any future production, newly shared occurrence, or changed helper must receive its own source-bound mapping and review.

Reservations would be committed when each corresponding semantic occurrence or relationship is constructed/attached, before it could be published; all arithmetic and total-budget subtraction must use checked operations and fail closed on overflow or exhaustion. Already reserved work for a discarded/replaced structure is not refunded. Parser failure and cancellation must not publish an executable AST. The same final cooperative checkpoint and allowed post-checkpoint return race remain; no cancellation or validator check is removed. How to store reservation state and how to define the total capacity remain design decisions, not implementation authorization.

## Conservative conditional numerical comparison

For the current parser-origin grammar only, let `S` be all V1 charges before the shared final validator, including work for discarded/replaced constructions. Let starred occurrence counts include **all** such constructed or inserted nodes, expressions, filter descriptors and branch records, including discarded ones; count occurrences rather than distinct shared memory. Let `T*` be template-child links, `H*` template-to-expression roots, `Q*` expression-child links and `A*` argument-loop occurrences. For this calculation a tentative argument attachment, even if later replaced, is counted once; transferring the same retained relationship from a builder into its final array is not a second reservation. The following is conditional on extending the existing final-tree construction/part mapping to every discarded or replaced construction and proving that each reserved future edge is attached at most once per constructed occurrence. SOEP-RQ1 proved the final-tree mapping, not that stronger starred extension; it remains a V2 proof obligation. Under that assumption, for a successful V1 parse reaching final validation,

```
N* + E* + F* + B* <= S + 1
T* <= N*;  H* + Q* <= E*;  A* <= Q* <= E*.
```

Using the illustrative schedule and reserving each distinct obligation once gives

```
R* = 8*(N*+E*) + 8*(T*+H*+Q*) + 6*(B*+F*+A*) + 1
   <= 22*S + 23.
W2 = S + R* <= 23*S + 23.
```

For the **restricted population that already reaches this point successfully under V1**, the V1 guard entails `S <= 32*n+4096`, so the deliberately loose logical comparison envelope is

```
W2 <= 736*n + 94231.
```

At `n = 1,048,576`, the current V1 allowance is 33,558,528 units; this illustrative V2 envelope is 771,846,167 units. This is a conservative conditional envelope, **not** a proposed V2 capacity. In particular it says nothing about a valid source that V1 exhausts before reaching validation, does not prove that `32*n+4096` is sufficient, and may substantially overestimate actual work. The exact coefficient proof for V1, any actual V2 admission formula and its compatibility effects remain open. No number here authorizes changing a limit.

If a later decision authorizes V2, require focused RED/GREEN accounting controls, per-identity before/after resource transitions, terminal-failure and synchronized-cancellation checks, full semantic and ownership conservation, and exact-source performance qualification. No double reservation, hidden refund, weakened sandbox or safety waiver is contemplated.
