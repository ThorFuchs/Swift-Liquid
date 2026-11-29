# SP00 portable marker decision

The source-owned frontend is feasible for the eight requested constructs.
The experiment leaves a compatibility decision for the two comment
lookahead markers. Production remains on the integrated parser.

## Proposed contract for review

Keep original Unicode bytes as text and literal data. Interpret structural
syntax over validated original source ranges. After a comment body encounters
an apparent output opener, the experiment accepts a byte occurrence of the
closing delimiter only when it precedes the next arbitrary byte occurrence
of the word `endcomment`. This check reads source without granting it
executable ownership. An actual closing comment directive still requires a
separately framed tag and valid nesting. Raw islands inside comments remain
opaque. Literal quote regions inside executable frames preserve their
previous source ownership contract.

Exact-byte marker recognition changes accepted input and needs explicit
maintainer approval. It is a possible portable grammar policy for 3.0.
An alternative is to retain the per-platform legacy policy until a
bounded compatibility representation is established. The C2b experiments
provide concrete reasons to hold that option open and no proof that an
equivalent bounded representation exists. A third option is to revise the
comment grammar itself, for example to remove the arbitrary-word lookahead.
That would require a new fixture inventory and separate semantic approval.
The prior performance exception remains unresolved under every unqualified
policy.

## Required dispositions

* The combining-mark witness accepts a separate post-comment output frame
  in all three modes in the experiment. Historical macOS and Linux reject
  before evaluation; pinned Ruby 5.14.0 accepts. The experiment invokes
  one registered host lookup and one filter in that separate frame. Hold
  this acceptance transition for explicit approval.
* The joiner witness changes the same invocation counts against macOS
  while the historical Linux and Ruby observations already accept.
  Hold the macOS scope change separately.
* Nested-comment and nested-raw shields retain zero callbacks. Verify
  this source-ownership invariant independently of approval for any
  newly accepted post-comment frame. Require review of all other newly
  accepted and newly rejected identities before adoption.
* Syntax rejections carry exact original locations in the experimental
  frontend. Preserve historic descriptions and diagnostic fields where
  required by the public contract. Distinguish known scope rejections,
  recoverable language diagnostics and unrelated operational errors.
* Multiline echo now projects directly from its original source range.
  The historical body rewrite projected an output node and omitted the
  original-source provenance flag. Verify emitted diagnostics and
  evaluator behavior before approving the new projection.
* Ruby quoted-delimiter divergences retain the prior source-ownership
  disposition. A raw Ruby equality observation does not supersede existing
  reviewed controls or authorize malformed recovery.

The differential evidence records each source and mode, both Swift
platform oracles, corrected C2b, the new slice, retained Ruby fixtures
and fresh pinned Ruby observations. It retains the 288 prior byte
prototype differences and 150 historical platform differences as
identity flags. Each mismatch has a hold, review or explicitly
unsupported disposition. Those dispositions are proposed and do
not collapse differences into passes.

Pair performance measurements with acceptance. The 1,000,048-byte
combining-mark case and the two smaller stress cases exercise different
acceptance outcomes in the slice and in historical Swift. Their timings
characterize the experimental mechanism but cannot close a historical
parity gate. Dense comments, missing markers and ordinary supported
templates supply complementary same-phase measurements.
