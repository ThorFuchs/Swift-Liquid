# Expose explicit host capabilities

Allow a template to request only the application operations that you register.

## Register a property

```swift
import Liquid

let product = LiquidHostObject("product", properties: [
    LiquidHostProperty("title") { "A Swift guide" }
])
let page = try LiquidTemplate("{{ product.title | escape }}")
let report = try await LiquidEngine().renderReport(page, options: .init(hostObjects: [product]))
// report.output is "A Swift guide"
```

The example is also present in the executable README consumer. The host chooses
the root, property names and implementations. A parsed template retains no
callbacks. Names use exact Unicode-scalar identity. With this property-only
object, unregistered names resolve to Liquid null. No implicit loader or object
reflection is involved.

## Choose a capability

- ``LiquidHostProperty``: an explicitly named, asynchronous property.
- ``LiquidHostDynamicProperty``: a registered prefix family. Exact properties
  take precedence; the longest matching prefix wins.
- ``LiquidHostIndexer``: explicit typed-key handling. The host decides which keys
  it permits; the engine does not coerce integer keys into strings.
- ``LiquidHostObject``: selected boxed values, finite sequences and explicit
  opaque representations; not arbitrary Ruby objects.
- ``LiquidHostNode``: bounded integer-valued nodes with explicit nested
  properties and typed results.

## Trust and failure boundaries

Callbacks are trusted application code and may suspend. The host is responsible
for its authorization, Sendable captures, synchronization and cooperative
cancellation. Logical engine limits are not a process sandbox or a deadline.
Callbacks can opt into eligible recovery with ``LiquidCallbackFailure``;
unexpected errors and cancellation remain terminal. The engine does not
automatically escape HTML output.

See <doc:ReportRendering> for composition and diagnostic policies,
<doc:LimitsAndConcurrency> for invocation limits, and the full
[host capability contract](https://github.com/ThorFuchs/Swift-Liquid/blob/main/Documentation/HostObjects.md)
for admitted value forms, precedence and partial-binding restrictions.
