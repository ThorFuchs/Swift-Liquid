# Explicit report rendering

`LiquidEngine.compile` delegates to `LiquidTemplate` with the engine's limits. A parsed template can be reused across render invocations and tasks. Each report call owns its renderer, counters, diagnostic collection and optional measurement. The report route checks the current engine's source and nesting limits for parsed roots and parsed partials.

```swift
let engine = LiquidEngine()
let template = try engine.compile("Hello, {{ name }}!")
let report = try await engine.renderReport(
    template, context: ["name": "Ada"],
    options: .init(policy: .recover, collectMetrics: true)
)
// report.output == "Hello, Ada!"
// report.hasErrors == false
```

A composition is exactly one of no partials, parsed dictionary, lazy sources, or exact registry. Lazy sources are admitted with the root and parsed on selection; an invalid unused source is not parsed. They inherit the root's syntax mode. Exact registries prepare all entries before rendering, including unused entries, and have a separate syntax mode for raw entries. Parsed inputs must use the standard extension profile. Exact registries reject nonempty host roots before callbacks; other routes permit registered host roots. The closed system environment remains a separate API.

The report method throws `LiquidOperationFailure` for known engine failures. `CancellationError` and unexpected callback errors, including callback-thrown `LiquidError` values, propagate unchanged. `LiquidFilterFailure` and `LiquidHostFailure` are explicitly recoverable under `.recover` and produce `LiquidIssue` diagnostics; an error-free output has an empty diagnostics array. Error text is included or suppressed according to existing Liquid recovery behavior. Compatibility methods retain their existing errors and results.

A `LiquidIssue` contains a stable code, phase, message and optional verified source/resource. For this increment, source byte extents are unavailable; an original line and partial name are included only when the existing renderer establishes them. A `nestingDepth` limit error does not identify which depth was exhausted and therefore has no resource identity. Messages may include callback-provided data.

When `collectMetrics` is false, no timing snapshot is collected. For parsed and lazy-source compositions, total duration begins before source admission and parsed-root validation; lazy partial parsing is included in total duration and `parseDuration` is nil. For exact registries, total duration begins before report-specific partial-profile screening and exact preparation; `parseDuration` sums actual raw-entry parsing and is nil when all entries are parsed. Existing counters and timing infrastructure are shared. Source bytes include all supplied partials, including unused ones. Metrics are returned only after successful output admission; errors and cancellation return no report. Logical work counters are not memory, CPU or wall-time guarantees.

When the engine parses a selected lazy partial or raw exact-registry entry and
finds invalid syntax, the report identifies the actual stored partial name with
an unavailable byte extent. Recovered partial diagnostics also retain the stored
name's exact UTF-8 bytes. The source-owned compiler retains the original
source internally, but the report does not automatically expose every
compiler coordinate or byte range. When a verified public extent or
coordinate is unavailable, the report leaves it unavailable. A selected
partial's compilation work-limit failure is also projected with its actual
stored identity, compilation phase and resource `.other("parseWork")`.
Compatibility routes retain their established error types.
