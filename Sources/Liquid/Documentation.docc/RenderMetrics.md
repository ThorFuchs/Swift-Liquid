# Render metrics

Measure one invocation without changing its rendering or failure policy.

## Overview

Pass `collectMetrics: true` in ``LiquidReportOptions`` to
``LiquidEngine/renderReport(_:context:options:)``. The report then carries immutable
``LiquidRenderMetrics``; with the `.recover` policy it also recovers eligible failures,
while syntax, invalid values, quotas, cancellation and unexpected host errors still
throw. Failed invocations return no metrics.

```swift
let greeting = try LiquidTemplate("Hello, {{ name }}!")
let report = try await LiquidEngine().renderReport(
    greeting, context: ["name": "Swift"], options: .init(collectMetrics: true)
)
print(report.output)
print(report.metrics?.totalDuration as Any)
```

The 1.2 methods `renderWithMetrics` and `renderWithDiagnosticsAndMetrics`, which
return ``LiquidMeasuredRenderResult``, are deprecated since 4.1 and removed in 5.0.

Total duration uses a monotonic clock through final output admission and includes
host suspension. Source-map calls report parsing time for the root; selected
source partials are parsed lazily and included in total time.
Parsed dictionary calls have nil parse time; exact registries retain their eager
preparation measurement. Parse time is included in
total time. The Liquid date reference clock is independent.

Counts describe admitted source bytes, final output bytes, consumed evaluator
steps, loop iterations and context/filter value visits. Partials share the same
budget. Counters follow the existing execution paths, including optimizations and
recovery. They are not allocations, CPU instructions or a portable cost model.
Ordinary APIs collect no timing, and no engine/template retains mutable metrics.

`liquid render --metrics PATH` writes a separate JSON metrics document after
rendered output delivery. It measures the prepared parsed-template call, excluding
CLI I/O and parsing. The metrics schema is independent of `analyze` JSON. A metrics
write failure fails the command even if output was delivered; the two outputs
are not a transaction. See the repository's metrics guide for schema 1 and I/O rules.
