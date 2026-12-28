# JSON contexts

Render templates from JSON files, Swift-JSON values and `Encodable` models.

## Overview

From 4.0, Swift-Liquid reads JSON through
[Swift-JSON](https://github.com/ThorFuchs/Swift-JSON), its only package dependency.
Every engine entry point still takes a ``LiquidObject`` context. Build the context
once from your JSON source, then reuse it for any number of renders.

## From JSON text or bytes

```swift
let data = try Data(contentsOf: URL(fileURLWithPath: "site.json"))
guard case .object(let context) = try LiquidValue(parsing: data) else {
    throw ContextError.rootIsNotAnObject
}
let page = try await LiquidEngine().render(template: source, context: context)
```

`LiquidValue(parsing:limits:numbers:)` accepts a `String` or any collection of UTF-8
bytes. It keeps member order and rejects duplicate keys, trailing data and documents
beyond the Swift-JSON limits you pass (`.balanced` by default). A failure is a
``LiquidError`` with code ``LiquidDiagnosticCode/invalidJSON`` and the byte offset, line and column, or the JSON Pointer of a
rejected number.

## From Swift-JSON values

When your application already holds Swift-JSON values, convert them without
reparsing:

```swift
import JSON

let context = try LiquidObject(jsonObject)          // a JSONObject
let value = try LiquidValue(json)                   // any JSON value
let back = try JSON(value)                          // and back again
```

## From Encodable models

```swift
struct Page: Encodable { let title: String; let tags: [String] }

let context = try LiquidObject(encoding: Page(title: "Hello", tags: ["swift"]))
```

`LiquidObject(encoding:options:numbers:)` encodes through Swift-JSON's
`JSONValueEncoder`, without reflection. The model must encode as a keyed container.

## Numbers

The standard ``LiquidJSONNumberPolicy`` maps a number written without a fraction or
exponent to an `Int64` integer and rejects it when it does not fit. Any other number
becomes the nearest finite `Double`. ``LiquidJSONNumberPolicy/nearestDouble`` keeps
the 3.0 behavior for out-of-range integers, and
``LiquidJSONNumberPolicy/shortestRoundTrip`` rejects decimals that a `Double` cannot
spell exactly. Integers are 64 bits on every platform, including `wasm32`.

## Large sites

A generated site with about 1,000 entries exceeds the default render budget for
context values. Render it with ``LiquidLimits/site``:

```swift
let engine = LiquidEngine(limits: .site)
```

For the closed system environment, `LiquidSystemEnvironment(_:numbers:limits:)`
admits each member of a `JSONObject` as one root, and
`LiquidSystemEnvironment.Limits.site` sizes its construction budget to match.

## On the command line

`liquid render page.liquid --data site.json` reads the same JSON rules. Add
`--data-pointer /site` to render with only the object at that JSON Pointer.
See <doc:CommandLine>.

## See also

- <doc:ValuesAndJSON>
- ``LiquidJSONNumberPolicy``
