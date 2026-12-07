# Combined public surface — dependency map, not a ratified specification

| Developer operation | CLI or Swift entry point | Shared engine contract | Qualification still required |
|---|---|---|---|
| Render | `render` / `LiquidEngine.render` | invocation-owned context, limits, errors and cancellation | API-01 request/recovery/error decisions and CLI stream/exit probes |
| Compose partials | `--partials` / dictionary, lazy resolver or exact registry | distinct identity, admission and preparation timing | deliberate filesystem/name migration and pre-effect tests |
| Diagnose | current stderr / `LiquidDiagnostic`, `LiquidRenderFailure`, `LiquidError` | no invented provenance; foreign errors and cancellation preserved | API-01 diagnostic vocabulary and CLI JSON/exit decision |
| Inspect | `analyze` / template and dependency inspection | non-executing; syntactic reads and graph findings | alias/schema and callback-free verification |
| Measure | `--metrics` / measured render APIs | logical metrics, successful invocations, explicit timing boundaries | output/sidecar sequencing and schema preservation |

CLI owns arguments, acquisition, filesystem and process results. The engine owns language, evaluation, source/profile admission and quotas. API-01 decisions have not been independently shown ratified; this document cannot assert a final combined public-surface contract.
