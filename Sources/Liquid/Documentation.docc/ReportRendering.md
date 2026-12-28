# Choose a render report

Use one explicit operation policy for completed output, recovered diagnostics and optional measurements.

## Compile once and render

```swift
import Liquid

let engine = LiquidEngine()
let template = try engine.compile("Hello, {{ name }}!")
let report = try await engine.renderReport(
    template, context: ["name": "Ada"],
    options: .init(policy: .recover, collectMetrics: true)
)
// report.output == "Hello, Ada!"
// report.hasErrors == false
```

The example is also present in the executable README consumer. Compilation
uses the engine's limits. The parsed template is immutable and can be shared.
Each invocation owns its report, renderer, counters and optional measurements.

## Select one composition

Use ``LiquidReportOptions`` to select ``LiquidComposition``:

| Composition | Behavior |
| --- | --- |
| `.none` | No supplied partials (default). |
| `.parsed` | Explicit dictionary of immutable parsed templates. |
| `.lazySources` | Admitted source dictionary; parse on selection, with optional name resolver. |
| `.exactRegistry` | Prepare every registry entry eagerly with its explicit mode. |

The registry route rejects nonempty ordinary host roots before callbacks.
Parsed inputs may use application extension profiles. Closed system templates
use ``LiquidEngine/renderReport(_:environment:registry:options:)`` with a resident
environment and an exact registry; the same options apply, except that the
registry is the composition and host objects are refused.

## Handle failures explicitly

The default ``LiquidExecutionPolicy`` is `.fail`. Use `.recover` only when your
application intentionally accepts eligible recovered output. Inspect
``LiquidRenderReport/hasErrors`` or its diagnostics before publishing that output.
Known terminal engine failures in this API throw ``LiquidOperationFailure``.
Cancellation and unexpected callback failures propagate unchanged.

A ``LiquidIssue`` has a stable code, operation phase, message and optional verified
source/resource identity. Source extents or coordinates that cannot be
established are unavailable; do not assume every parse error has a byte range.
Messages can contain application data. Metrics are opt-in and returned only
after successful output admission.

The existing render, diagnostic and metrics APIs remain compatibility paths.
See <doc:ErrorRecovery>, <doc:RenderMetrics>, and the
[report contract](https://github.com/ThorFuchs/Swift-Liquid/blob/main/Documentation/ReportRendering.md)
for exact composition, recovery and timing boundaries.
