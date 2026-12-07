# CLI migration to 3.0

The `analyze` forms continue to work. New integrations can use `inspect template` and `inspect dependencies`; these forward to the same inspection operations and retain their schema-1 fields.

The CLI now rejects competing stdin roles, such as `render - --data -`, before reading either input. It also rejects output and metrics destinations that alias inputs, discovered partials or one another. Render to a separate file and replace inputs explicitly outside the CLI if a workflow needs that behavior.

Failures now have distinct nonzero categories rather than a universal exit 1. Scripts that test specifically for exit 1 should test the appropriate documented category or any nonzero status. `--diagnostics json` explicitly selects a machine-readable stderr document; text remains the default. These are behavioral changes to the CLI. The existing Swift entry points and their error identities remain compatibility paths; the report API introduces separately typed failures and diagnostics.
