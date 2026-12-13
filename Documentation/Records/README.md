# Engineering records

These documents are retained history: completed performance investigations,
adopted roadmaps of earlier releases and closed conformance reviews. They are
not current API guidance. For current behavior, start with the
[developer documentation](../README.md).

Records keep their original wording and evidence links. A record that says
"current" or "next" describes the state when it was written.

## Performance investigations

Methodology and current measurement policy live in [Performance](../Performance.md)
and [measured maintenance](../MeasuredMaintenance.md).

- [1.1](Performance/PerformanceReview-1.1.md) and [1.3.1](Performance/PerformanceReview-1.3.1.md) release reviews
- [Interpolation](Performance/PerformanceReview-Interpolation.md)
- [Caller dates](Performance/PerformanceReview-CallerDate.md) and [recurring dates](Performance/PerformanceReview-RecurringDate.md)
- [Date CPU and executor tracing](Performance/PerformanceReview-DateTracing.md)
- [Date recognition](Performance/PerformanceReview-DateRecognition.md) ([data](Performance/PerformanceReview-DateRecognition-Data.md))
- [Date optimizations](Performance/PerformanceReview-DateOptimizations.md) ([data](Performance/PerformanceReview-DateOptimizations-Data.md))
- [Parser operations](Performance/PerformanceReview-ParserOperations.md) ([data](Performance/PerformanceReview-ParserOperations-Data.md))

Frozen study plans and drivers referenced by these records are anchored by
`archive/perf-*` tags.

## Release roadmaps

- [1.1](Roadmaps/Roadmap-1.1.md), [1.2](Roadmaps/Roadmap-1.2.md),
  [1.3](Roadmaps/Roadmap-1.3.md) and [2.1](Roadmaps/Roadmap-2.1.md)

## Conformance reviews

The active independent suite track remains in [LQ1](../LQ1/README.md); see
[conformance](../Conformance.md) for current results.

- [LQ1-R2 triage](Conformance/LQ1-R2/README.md)
- [LQ1-R3 runtime semantics](Conformance/LQ1-R3/README.md)
- [LQ1-R5 diagnostic contract](Conformance/LQ1-R5/DIAGNOSTIC_CONTRACT.md)
- [LQ1-R6 expected-token diagnostics](Conformance/LQ1-R6/EXPECTED_TOKEN_DIAGNOSTICS.md)
- [U4-Q registry audit](Conformance/U4-Q/README.md)

Paths recorded in the [extraction manifest](../Architecture/ExtractionManifest.json)
and retained receipts name these files at their original `Documentation/` locations.
