# Recovering runtime errors

Return output together with diagnostics when recovery is intentional.

## Overview

``LiquidEngine/render(template:context:templates:syntaxMode:)`` throws when a
runtime operation fails. The CLI uses this behavior. For applications that need
Ruby-style recovery, call ``LiquidEngine/renderReport(_:context:options:)`` with the
`.recover` policy:

```swift
let page = try LiquidTemplate("A{% assign b = items | reject: missing %}B")
let report = try await LiquidEngine().renderReport(
    page, context: ["items": ["x"]], options: .init(policy: .recover)
)
// output: AB; one diagnostic for the undefined property
```

``LiquidRenderReport/diagnostics`` preserves encounter order, available line
numbers, and partial names. A result with diagnostics is not an error-free
render. Each invocation owns its errors and scopes.

Assignments suppress error text while recording diagnostics, in every syntax mode
(strict2 since Ruby Liquid 5.14.1). Output expressions and `echo` emit error text. Resource exhaustion,
unsupported values, cancellation and syntax errors still throw.

For new integrations needing stable issue codes, phases, optional source/resource
identity and a single explicit composition policy, see <doc:ReportRendering>.
Since 4.1 the report API is the one complete entry point. The older
`renderWithDiagnostics` methods, which return ``LiquidRenderResult``, are deprecated
and removed in 5.0.
A known terminal report failure is a ``LiquidOperationFailure``; an unexpected
callback error or cancellation propagates unchanged.
