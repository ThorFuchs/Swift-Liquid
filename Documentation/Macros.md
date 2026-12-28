# Extension macros

The `LiquidMacros` library (new in 4.3, ADR 0004 amendment) writes
[custom filters](CustomFilters.md), [custom tags](CustomTags.md) and their extension
profile from ordinary Swift functions. The macros are sugar: everything they generate is
public `Liquid` API, so a filter written by hand and one written with `@LiquidFilter`
behave the same.

The macros need swift-syntax and are behind the `Macros` package trait, which is off by
default. Without the trait the `LiquidMacros` module is empty and swift-syntax is neither
resolved nor built:

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Liquid.git", from: "4.3.0", traits: ["Macros"]),
// …
.target(name: "App", dependencies: [
    .product(name: "Liquid", package: "Swift-Liquid"),
    .product(name: "LiquidMacros", package: "Swift-Liquid"),
])
```

## Example

```swift
import Liquid
import LiquidMacros

@LiquidExtension("com.example.shop")
enum Shop {
    // {{ price | money }}  {{ price | money: 0, currency: "USD" }}
    @LiquidFilter
    static func money(_ amount: Double, _ digits: Int64 = 2, currency: String = "EUR") -> String {
        // …
    }

    // {% box "note" %}…{% endbox %}
    @LiquidTag(body: .liquid)
    nonisolated(nonsending) static func box(_ style: String, call: LiquidTagCall) async throws -> String {
        "<div class=\"\(style)\">" + (try await call.renderBody()) + "</div>"
    }
}

let template = try LiquidTemplate(source, extensionProfile: try Shop.profile)
```

`@LiquidFilter` adds `moneyFilter: LiquidFilter`, `@LiquidTag` adds `boxTag:
LiquidTagDefinition`, and `@LiquidExtension` adds `filters`, `tags` and
`profile { get throws }`. Engine-wide filters work too: `LiquidEngine(filters: Shop.filters)`.
Inside a type the functions must be `static`; global functions work without a type.

## Signatures

| Parameter | Meaning |
| --- | --- |
| first parameter of a filter, unlabeled (`_`) | the filter input |
| further unlabeled parameters | positional arguments, in order |
| labeled parameters | named arguments; the label in snake_case is the name |
| a default value or an optional type | the argument may be omitted; Liquid `nil` becomes `nil` for an optional type |
| `LiquidFilterContext`, any label | the filter or tag context |
| `LiquidTagCall`, any label (tags only) | the tag call: `renderBody()`, `renderPartial(_:assigning:scope:)`, `markup`, `partialName`, `rawBody` |

Parameters and results are `LiquidValue`, `String`, `Int64`, `Double`, `Bool`,
`[LiquidValue]`, `LiquidObject` or optionals of these. A filter may return
`LiquidFilterResult` to declare origins; a tag returns `String`. Liquid integers are
`Int64` on every platform (ADR 0003), so `Int` is rejected with a fix-it. Functions may be
`async` and `throws`. Since 5.0 the callbacks run `nonisolated(nonsending)` (#101): an
`async` function that takes a `LiquidFilterContext` or `LiquidTagCall` must be
`nonisolated(nonsending)` too, or its module enables the `NonisolatedNonsendingByDefault`
upcoming feature. See "Callback isolation (5.0)" in [CustomFilters.md](CustomFilters.md).

Values are never coerced, as with `LiquidFilterArguments`. A value of another type, a
missing required argument, an extra positional argument or an unknown named argument
throws `LiquidCallbackFailure`, which diagnostic rendering recovers like any filter failure.

| Attribute argument | Effect |
| --- | --- |
| `@LiquidFilter("name")`, `@LiquidTag("name")` | the Liquid name; by default the function name in snake_case (`priceTag` becomes `price_tag`) |
| `@LiquidFilter(origin:)` | `LiquidFilterOriginBehavior` for origin recording |
| `@LiquidTag(markup:)` | the markup grammar; by default `.arguments` when the function takes arguments, `.none` otherwise |
| `@LiquidTag(body:)` | makes a block tag with a `.liquid` or `.raw` body |
| `@LiquidExtension(replacingStandardFilters:replacingStandardTags:)` | standard names that members replace (ADR 0004 decision 3) |

## Compile-time errors

The macros report at the attribute or parameter what `Liquid` would otherwise reject when
the filter, tag or profile is created: invalid or reserved names, standard filter and tag
names that are not listed as replaced, two members with the same Liquid name, and
signatures that cannot map to Liquid values. The macros accept ASCII names only.

## Platforms and build cost

The generated code is plain Swift and builds wherever `Liquid` builds, including WASI;
only the compiler plugin needs swift-syntax, and it runs on the build host. A debug build
with SwiftPM's prebuilt swift-syntax adds little; a build from source adds several
minutes on a clean machine.
