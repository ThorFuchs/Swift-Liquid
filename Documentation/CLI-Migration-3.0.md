# CLI migration to 3.0

Existing `analyze` commands remain supported. New scripts can prefer the
canonical inspection routes without changing the existing schema-1 fields:

| 2.x spelling | 3.0 canonical spelling |
| --- | --- |
| `liquid analyze page.liquid --format json` | `liquid inspect template page.liquid --format json` |
| `liquid analyze page.liquid --dependencies --format json` | `liquid inspect dependencies page.liquid --format json` |

## Exit codes and diagnostics

Failures have distinct nonzero categories rather than a universal exit 1.
For scripts that only require success or failure, test for zero versus nonzero.
For scripts that need to distinguish failures, inspect the documented categories.
For example, a syntax error is exit 4 in 3.0:

```sh
if liquid validate page.liquid --diagnostics json 2>diagnostics.json; then
    echo "Valid template"
else
    status=$?
    printf 'Validation failed (exit %s)\n' "$status" >&2
fi
```

The JSON diagnostics document is emitted on stderr, including on success.
Render output remains on stdout or in the selected output file. See the
[CLI reference](CLI.md) for the complete exit table, schema and limits.

## Input and output roles

The CLI rejects competing stdin roles, such as `render - --data -`, before
reading either input. It also rejects output and metrics destinations that alias
inputs, discovered partials or one another. Use a separate destination and
replace an input explicitly outside the CLI if needed.

The existing Swift entry points and their error identities remain compatibility
paths. The [report API](ReportRendering.md) introduces separately typed failures
and diagnostics. See the [3.0 upgrade notes](Releases/3.0.0.md) for language changes.
