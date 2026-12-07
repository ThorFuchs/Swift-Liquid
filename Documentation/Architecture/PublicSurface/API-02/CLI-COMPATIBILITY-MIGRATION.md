# CLI 2.x → 3.0 migration — draft

Keep `render`, `validate`, `analyze`, existing option names and analyze JSON schema 1. Proposed `inspect template` and `inspect dependencies` are aliases to the same library inspection operations; old `analyze` must retain its observed schema and field meaning. Syntactic variable reads are not a required-input schema.

Potential deliberate changes needing approval: reject duplicate stdin ownership before reading; reject input/output file aliases currently accepted; use command-specific help; introduce versioned diagnostic JSON and distinct nonzero statuses; unify partial discovery only after exact name identity, collision, source-admission, hidden/link and error-precedence policies are decided. Output and metrics remain separate writes. A registry-based route must not silently change existing dictionary-name behavior. No current behavior has been changed by this draft.
