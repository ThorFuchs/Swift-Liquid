# Values and JSON

Use typed Sendable values and preserve object member order.

## Swift literals

``LiquidValue`` supports string, integer, floating-point, Boolean, nil, array,
and object literals. ``LiquidObject`` retains the insertion order of its entries.
Repeated literal keys replace the value at the original position.

```swift
let context: LiquidObject = [
    "name": "Ada",
    "active": true,
    "roles": ["author", "editor"]
]
```

Only nil and false are falsy. Zero, empty strings, and empty collections are
truthy in Liquid. This differs from many other programming languages.

## JSON input

`LiquidValue(parsing:limits:numbers:)` reads a complete
document with Swift-JSON, preserves object order, and rejects malformed syntax,
duplicate keys, trailing bytes, excessive depth, and numbers outside the number
rule. Errors are ``LiquidError`` values with code ``LiquidDiagnosticCode/invalidJSON``, a byte offset, line and column;
a rejected number also names its JSON Pointer.

```swift
let value = try LiquidValue(parsing: #"{"name":"Ada","active":true}"#)
```

The standard ``LiquidJSONNumberPolicy`` turns a number spelled without a fraction
or exponent into an `Int64` integer and rejects it when it does not fit. A number
with a fraction or exponent becomes the nearest finite `Double`. Choose
``LiquidJSONNumberPolicy/nearestDouble`` to turn out-of-range integers into
`Double` values instead, as the 3.0 reader did. Encode exact large numbers as
strings when an application needs them.

`LiquidValue(_:numbers:)` converts a Swift-JSON `JSON` value, and
`JSON(_:limits:)` converts a ``LiquidValue`` back. Import `JSON` where its types
appear in your code. The deprecated `LiquidValue(json:)` forwards to the parser
with the standard rule.

## JSON contexts and Encodable models

Every `LiquidEngine` entry point takes a ``LiquidObject`` context. Convert JSON
or an `Encodable` model to one once and reuse it for any number of renders:

```swift
let context = try LiquidObject(encoding: page)        // Encodable, no reflection
let other = try LiquidObject(jsonObject)               // Swift-JSON JSONObject
```

`LiquidValue(encoding:options:numbers:)` encodes any model through Swift-JSON's
`JSONValueEncoder`. ``LiquidJSONNumberPolicy/shortestRoundTrip`` is a strict policy
for content pipelines: a fraction converts only when Swift's shortest `Double`
spelling denotes the same decimal.
