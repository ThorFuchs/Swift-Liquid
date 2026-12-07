# Consumer journeys — current witnesses and proposed direction

`prototypes/CURRENT-JOURNEYS.swift` contains a single scoped executable current-API witness. Its actual command result is in `evidence/journeys-attempt3.log`; earlier failed consumer attempts are retained. The witness is not a complete qualification of any journey. Proposed API examples below are sketches, not production declarations or executable claims.

| Journey | Current concrete path | Remaining design evidence |
|---|---|---|
| J01 First render | `try await LiquidEngine().render(template: "Hello, {{ name | escape }}!", context: ["name": "Swift"])` | Exercise errors and individual Swift literal types. |
| J02 Reuse | `let t = try LiquidTemplate("Hello, {{ name }}!"); let output = try await LiquidEngine().render(t, context: ["name": "Ada"])` | Lower capacities and incompatible profiles; source and cross-engine identity. |
| J03 Thousands of pages | Retain a parsed `LiquidTemplate`, supply independent contexts, use a task group with caller-controlled concurrency. | Production scale, caching policy, repeated partial preparation and registry profile compatibility. |
| J04 Typed data | `let values: LiquidObject = ["n": 42, "x": nil]; let absent = values["missing"]` | Context merging/extraction design and separate explicit model-conversion admission. |
| J05 Composition | `let r = try LiquidTemplateRegistry([.init("p", .raw("Hello"))]); let s = try await LiquidEngine().render(template: "{% render 'p' %}", registry: r)` | Compare lazy resolver, dictionaries and exact registry; authorization policy and preparation precedence. |
| J06 Filter | `let f = LiquidFilter("greet") { value, _, _ in value }; let engine = try LiquidEngine(filters: [f])` | Arguments, failures, name protection and Sendable cases. |
| J07 Host | `let a = LiquidHostObject("article", properties: [LiquidHostProperty("title") { "Swift Liquid" }])` | All specialized capabilities and unsupported combinations; callback traces. |
| J08 Diagnostics | `let result = try await LiquidEngine().renderWithDiagnostics(template: "OK")` | Recovery with an actual diagnostic, located failure, terminal errors and output error text. |
| J09 Inspection | `let e = LiquidEngine(); let t = try LiquidTemplate("Hi"); let inspection = try e.inspect(t); let deps = try e.inspectDependencies(t)` | Dynamic/missing refs, cycles, no callbacks and source identity. |
| J10 Controls | `let measured = try await LiquidEngine().renderWithMetrics(template: "Hi")` | Limits, cancellation, reference clock, concurrent render timing and terminal failure. |

A possible future advanced API would pass a typed composition choice and reporting policy per invocation and return a report with `output`, `diagnostics` and optional metrics. A small isolated type sketch (`prototypes/PROPOSED-CONTRACT.swift`) type-checks against the candidate module. It has no rendering method or behavior; labels, recovery, error semantics and permitted combinations remain undecided.
