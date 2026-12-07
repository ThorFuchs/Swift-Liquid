# CLI developer journeys — evidence and design gaps

Commands below use the current executable unless marked proposed. Fixture names refer to the temporary fixtures defined in `evidence/observe-cli.py`; exact captured streams/status/files are in `evidence/observations.json`. Paths are redacted to `<ROOT>`. The metrics timing number varies. The 60-case existing CLI regression receipt is `evidence/check-cli.log`.

| ID | Command / fixture | Observed stdout; stderr; exit; effects | Status / failure variants |
|---|---|---|---|
| CLI-J01 | `liquid render <ROOT>/page.liquid --data <ROOT>/context.json --partials <ROOT>/parts` | `Hello Ada P:Ada`; empty; 0; reads inputs | Existing, executed. Missing file, syntax and UTF-8 failure retained separately. |
| CLI-J02 | `printf 'Hello {{ name }}' \| liquid render - --data <ROOT>/context.json` | `Hello Ada`; empty; 0; stdin consumed | Existing, executed. Double stdin currently fails after consuming stream. |
| CLI-J03 | J01, data `{"name":"Ada"}` | As J01 | Existing, executed. Non-object/duplicate keys exit 1. |
| CLI-J04 | J01, partial `p.liquid` = `P:{{ name }}` | As J01 | Existing, executed. Full collision/link/race policies remain open. |
| CLI-J05 | J01 plus `--output <ROOT>/out.txt` | empty; empty; 0; output contains `Hello Ada P:Ada` | Existing, executed. Invalid source exits 1 and preserves old destination. Input alias can overwrite input. |
| CLI-J06 | `liquid validate <ROOT>/page.liquid` | `Valid Liquid template.\n`; empty; 0; root read | Existing, executed. Syntax error exits 1; does not validate partials. |
| CLI-J07 | `liquid render - --strict-filters`, stdin `{{ name \| unknown }}` | empty; `liquid: Liquid render: Undefined filter 'unknown'\n`; 1 | Existing, executed; syntax mode validation separately observed. |
| CLI-J08 | `liquid validate <ROOT>/bad.liquid --syntax-mode strict` | empty; `liquid: Liquid syntax at 1:7: Unexpected token: %}\n`; 1 | Current human diagnostics executed; structured syntax JSON proposed, not implemented. |
| CLI-J09 | strict-filter witness J07 | As J07 | Current human runtime diagnostic executed; structured JSON and recovery policy unimplemented. |
| CLI-J10 | `liquid validate -`, stdin 1,048,577 ASCII `x` bytes | empty; `liquid: Input exceeds 1048576 bytes\n`; 1 | Existing root input cap executed; proposed configurable limits are not implemented. |
| CLI-J11 | `liquid analyze <ROOT>/page.liquid --format json` | schema 1 summary plus newline; empty; 0 | Existing, executed; inspect alias proposed. |
| CLI-J12 | `liquid analyze <ROOT>/page.liquid --dependencies --partials <ROOT>/parts --format json` | `liquid.dependencies`, schema 1; empty; 0 | Existing, executed; missing reference is a finding and exits 0. |
| CLI-J13 | `liquid render page.liquid --reference-time VALUE` | No current successful contract | Proposed; flag not implemented; clock scope/format unresolved. |
| CLI-J14 | `printf ok \| liquid render - --metrics <ROOT>/metrics.json` | `ok`; empty; 0; schema-1 metrics file, parseNanoseconds null | Existing, executed; late write failure is separately covered by 60-case script. |
| CLI-J15 | Existing failures above | Empty stdout for examples; `liquid:` errors; 1 | Current success/nonzero executed; proposed category codes not implemented. |
| CLI-J16 | `liquid completion zsh` | No current successful contract | Proposed; generation/installation not implemented. |
| CLI-J17 | Existing analyze commands J11/J12 | Existing schema-1 outputs and status as above | Executed against candidate; published 2.0 CLI cross-version comparison remains outstanding. |
| CLI-J18 | `liquid --version` | `Swift-Liquid 2.0.0\n`; empty; 0 | Existing hardcoded version executed. Fresh public installation, binary distribution and provenance not executed here. |

Proposed behavior is not a passing integration result. Full stdout and stderr for successful JSON cases, individual input bytes, exit statuses and filesystem observations are retained in the machine-readable receipt. Actual interruption, all input file kinds and cross-platform behavior remain unexecuted.
