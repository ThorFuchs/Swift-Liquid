# SP03.1a conditional diagnostic inventory

This experimental frontend retains the original-source ownership boundary. Its
internal envelope is `SPFailure.syntax(message, byteOffset)` for a language
syntax failure and `SPFailure.unsupported(reason, byteOffset)` for an
unimplemented projection. A source-owned syntax error becomes
`LiquidError.syntax` with a one-based line and Unicode-scalar column; the
original byte offset identifies a point, not a token span. `CancellationError`
and `LiquidError.limitExceeded` remain operational errors and are not
converted into syntax errors. No syntax rejection publishes a partial AST.

| Diagnostic family | Detection owner | Position |
| --- | --- | --- |
| Invalid expression or condition token | `SPExpressionReader` | Current owned byte or inspected invalid byte |
| Tag header syntax | Source-owned tag projection | Header position in original source |
| Unexpected or duplicate/mismatched branch transition | Current conditional frame | Opening byte of directive |
| Unexpected or mismatched close | Current conditional frame | Opening byte of closing directive |
| Unclosed conditional | Current conditional frame | Opening byte of the unclosed frame |
| Unclosed quoted frame | Structural framer | Position reported by the framer |
| Work exhaustion and cancellation | Invocation budget and cooperative checkpoints | Operational failure, not a language diagnostic |

Strict-mode terminal token diagnostics inspect only owned header bytes. A
bounded diagnostic-only lexical scan may inspect the rest of an already
rejected header to preserve the reference lexer's error precedence; it does
not recover, interpret, select or execute later expressions. It treats quoted
bytes as inert, charges every byte inspection and propagates cancellation and
work exhaustion. The separate synchronized controls verify these properties.

Twenty exact malformed quoted-frame fixtures are in
`SP031A-DIAGNOSTIC-DISPOSITIONS.json`. Their proposed disposition preserves the
structural ownership rejection, while pinned Ruby reports an unexpected quote.
This is a proposal for Control Tower review, not an approved raw reference
match. Reference observations contain no comparable byte spans or scalar
columns; their absence must not be interpreted as location equivalence.

Previously unsupported strict conditional suffix cases now receive terminal
syntax diagnostics. The original assertions that expected unsupported remain
historical evidence, and their source-bound proposed transitions must be
reviewed independently. No public diagnostic API or production parser has
been changed by these experimental grammar decisions.

## SP03.1e decision

The Control Tower approved the twenty source-owned unclosed-quote diagnostic
divergences. Their exact identities, original bytes and historical observations
remain in the original proposal; `SP031E-REVIEWED.json` binds the approval to
those same identities and to independent framing and syntax controls. The raw
upstream comparator retains its failures and is never rewritten as passing.
