# Engine-scoped custom filters

Swift-Liquid 1.1 adds engine-scoped custom filters. The 1.0.0 tag keeps its
original API. The root package exports only the `Liquid` library and `liquid`
executable; from 4.0 its only package dependency is Swift-JSON (the `JSON` product, and from 4.2
also `JSONSchema`).

## Configuration

Create a `LiquidFilter` with a Sendable asynchronous callback, then pass filters
to the throwing engine initializer:

```swift
import Liquid

let label = LiquidFilter("label") { input, arguments, named in
    guard case .string(let text) = input,
          case .string(let prefix) = arguments.first else {
        throw LiquidCallbackFailure("Expected text and a prefix")
    }
    let separator: String
    if case .string(let value) = named["separator"] { separator = value }
    else { separator = ": " }
    return .string(prefix + separator + text)
}
let engine = try LiquidEngine(filters: [label], strictFilters: true)
let output = try await engine.render(
    template: "{{ title | label: 'Topic', separator: ' — ' | escape }}",
    context: ["title": "Swift & Liquid"]
)
// Topic — Swift &amp; Liquid
```

Names must be single identifiers accepted by the existing filter syntax.
Spelling is exact and case-sensitive, including Unicode scalar spelling.
The engine rejects invalid names, exact duplicates, and standard filter names
or aliases, including `h`. Configuration failures are `LiquidError.invalidValue`.
There is no override option or registration/removal operation.

The existing nonthrowing `LiquidEngine(limits:strictFilters:referenceTime:)`
initializer remains unchanged and installs no custom filters. Unknown filter
behavior remains controlled by `strictFilters`.

Shopify's open-source Liquid core has no `json` filter (it is a Shopify theme
filter), so the standard profile treats `json` like any unknown filter. An
application that wants one registers it under that name:

```swift
import JSON
import Liquid

let json = LiquidFilter("json") { input, _, _ in
    .string(try JSONWriter().writeString(JSON(input)))
}
let engine = try LiquidEngine(filters: [json], strictFilters: true)
// {{ tags | json }} renders ["swift","liquid"]
```

## Arguments and values

The callback receives the pipeline input, `[LiquidValue]` positional arguments,
and a `LiquidObject` of named arguments. Expressions are evaluated once:
positional arguments first in their source order, then named arguments in their
first-occurrence order. Repeated named arguments use the last expression at the
original position, matching the pinned Ruby parser's argument containers.
The parser permits positional and named arguments to be interleaved.

Values preserve nil, booleans, native integers, finite floating-point numbers,
strings, arrays, and ordered objects. Explicit object order and exact key
spelling survive both sides of the callback. Internal dictionaries without
ordering metadata, such as loop metadata, use UTF-8 key order at this boundary.
Ranges become bounded integer arrays. Direct `blank` and `empty` comparison
literals are rejected with `LiquidError.invalidValue`; they do not acquire new
public enum cases or silently become strings. Assignment retains its existing
Liquid coercion rules before a later filter sees the assigned value.

The admitted input and arguments together have a maximum UTF-8 payload size of
`outputBytes`, counting strings, object keys and named argument names. The returned
value has the same independent capacity. Every visited value consumes the
invocation's cumulative `contextValues` allowance, including the initial context,
callback input/arguments, and returned values. Traversal also charges
`renderSteps`, checks cancellation and enforces `nestingDepth`. All partials and
filter calls share these budgets. This can reject a large value even if a later
filter would reduce it.

Returned non-finite numbers, oversized payloads, excessive nesting, or exhausted
budgets fail before another filter or assignment can consume the value.
These failures remain operational errors in both rendering APIs.

### Typed arguments

`LiquidFilterArguments` reads arguments with a type check and no coercion. Positions
are zero-based in Swift; failure messages count from 1, as written in the template:

```swift
LiquidFilter("repeat_text") { input, positional, named in
    let arguments = LiquidFilterArguments(positional, named: named)
    try arguments.rejectUnknownNamed(["separator"])
    let count = try arguments.int(0)                                  // required integer
    let separator = try arguments.string(named: "separator", default: "")
    return .string(Array(repeating: input.stringValue ?? "", count: Int(count))
        .joined(separator: separator))
}
```

`string`, `int`, `double` and `bool` exist for positions (required, or with `default:`)
and for names (with `default:`). `double` also accepts an integer that a `Double`
represents exactly; every other accessor accepts only its own case, so `"3"` is not an
integer and `3` is not a string. A missing or mistyped argument throws
`LiquidCallbackFailure`, for example `argument 1 must be an integer, got a string`, which
recovers like any other filter failure. `value(_:)` and `value(named:)` return the value
without a check for filters that apply their own coercion. `LiquidValue` offers the same
case checks as `stringValue`, `int64Value`, `doubleValue`, `boolValue`, `arrayValue`,
`objectValue` and `isNull`.

## Output origins

When a report records output origins, a filter created with `LiquidFilter(_:body:)`
reports its result as unknown. `LiquidFilter(_:origin:body:)` declares how results
relate to the input: `.passthrough` (the input unchanged) or
`.derivedFromArguments` (computed from the input and every argument).
`LiquidFilter.resolving(_:body:)` returns a `LiquidFilterResult` whose
`LiquidValueOrigin` names the exact source, such as the entry a lookup filter found.
Declarations have no effect on rendering. See
[report rendering](ReportRendering.md#output-origins).

## Filter context

A filter created with `LiquidFilter(contextual:origin:body:)` receives typed arguments and
a `LiquidFilterContext` for the call. The context reads the template scope, names the
template being rendered and evaluates Liquid expressions given as strings, such as the
condition of a `where_exp`-style filter:

```swift
let whereExp = LiquidFilter(contextual: "where_exp") { input, arguments, context in
    let name = try arguments.string(0)
    let condition = try context.prepareCondition(try arguments.string(1))
    var kept: [LiquidValue] = []
    for item in input.arrayValue ?? [] {
        if try await context.evaluate(condition, binding: [name: item]) == .bool(true) {
            kept.append(item)
        }
    }
    return .array(kept)
}
// {{ books | where_exp: "book", "book.year >= minimum and book.tags contains 'swift'" }}
```

- `value(at:)` reads a `LiquidFieldPath` (or a root name plus keys) as `{{ path }}` would,
  through the same value bridge and budget as arguments. A missing value is `.null`; a
  path with a dynamic step is refused.
- `prepareExpression(_:)` takes what would appear inside `{{ }}`, filters included;
  `prepareCondition(_:)` takes what would appear in `{% if %}` and evaluates to `.bool`.
  Both parse with the template's syntax mode and profile, once per render for each
  source text. Anything that is not exactly one expression or condition, including text
  that would close the wrapping tag, throws `LiquidCallbackFailure`.
- `evaluate(_:binding:)` evaluates with the bindings shadowing scope variables for that
  evaluation only. Evaluation shares the render budget and cancellation and cannot
  change the scope. Inspection does not see these expressions.
- `templateName` is the current partial, or the root's name when it has one;
  `referenceTime`, `limits`, `syntaxMode` and `extensionProfile` describe the render.
- `isRecordingOrigins`, `inputOrigin` and `argumentOrigins` (positional then named) expose
  recorded origins; `LiquidFilter.resolving(contextual:body:)` returns a
  `LiquidFilterResult` with a declared origin.

The context is not `Sendable` and is valid only during the call: using it afterwards
throws. Filters without context keep the plain initializers and pay nothing for it.

## Opt-in JSON filter

`json` is not a standard filter. `LiquidFilter.json(named:indentation:)` provides one
shared implementation built on Swift-JSON, so consumers do not each write their own:

```swift
let engine = try LiquidEngine(filters: [.json(named: "jsonify")])
// {{ page | jsonify }}  ->  {"title":"Hello","tags":["a","b"]}
```

Objects keep their key order, integers are written as integers and decimals in their
shortest form (ADR-0003), and `indentation` (0 through 8 spaces) writes indented JSON.
The filter takes no arguments.

## Callback isolation (5.0)

Since 5.0, filter, tag, host and template-source callbacks are
`nonisolated(nonsending)` (SE-0461): they run on the caller's executor instead of
hopping to the global concurrent executor. Closures written in place and
`@concurrent` functions still convert. Two client patterns need a change:

- A stored closure of type `@Sendable (LiquidFilterContext) async throws -> …`
  (or another callback type with a non-Sendable parameter) no longer converts.
  Declare the stored type as `nonisolated(nonsending) @Sendable (…) async throws -> …`.
- Passing `LiquidFilterContext` or `LiquidTagCall` into your own plain `async`
  helper reports "sending risks causing data races". Mark the helper
  `nonisolated(nonsending)`, or enable the upcoming feature
  `NonisolatedNonsendingByDefault` in your target, as Swift-Liquid does.

## Failures and cancellation

Throw `LiquidCallbackFailure(message)` for an application filter failure that may
participate in explicit recovery. The raising API throws `LiquidError.rendering`
with `Filter 'name' failed: message`. `renderReport` with the `.recover` policy applies the existing
node recovery rules: assignments suppress error text in every syntax mode,
output/echo emit it, and failed assignments retain the old
value. Diagnostics include the available line and partial name. Error messages
also respect output capacity.

Unexpected callback errors propagate unchanged. Throwing `LiquidError` from a
callback does not opt it into recovery. Cancellation is checked before and after
the callback, including when it throws a recoverable failure; a cancelled task
cannot return recovered output instead. Cooperative callbacks should check
cancellation during their own long-running work.

Callbacks are trusted application code. They can perform work outside the engine,
and logical render limits cannot bound their allocations, I/O or execution time.
Keep captured state immutable or isolate it using Swift concurrency. A shared
engine may invoke the same callback concurrently.

## Extension profiles

From 4.1 a filter can also belong to an extension profile ([ADR 0004](Architecture/Decisions/ADR-0004-Public-Extension-API.md)).
A profile is a named component; a template parsed with it carries its filters:

```swift
let loud = try LiquidExtensionProfile(name: "com.example.loud", filters: [shout])
let quiet = try LiquidExtensionProfile(name: "com.example.quiet", filters: [whisper])
let profile = try LiquidExtensionProfile.combining([loud, quiet])
let page = try LiquidTemplate("{{ title | shout }}", extensionProfile: profile)
let html = try await LiquidEngine().render(page, context: ["title": "hi"])
```

- Names are lowercase identifier segments separated by dots. `standard` and
  `closedSystemV1` are reserved. Equality compares component names, so one name must
  stand for one meaning.
- `combining(_:)` is commutative and `standard` is neutral. The same component twice,
  the same filter name in two components, or the same replaced standard filter in two
  components is an error when combining.
- Profile filters apply to templates parsed with that profile, in addition to the
  engine's filters. The same name on the engine and in the profile is an error when a
  render starts. Parsed partials must use the root's profile when either carries
  filters; raw partial sources are parsed with the root's profile.
- `contains(_:)` tests for a component; closed-system rendering requires
  `contains(.closedSystemV1)`.
- The report route (`renderReport`) still requires the standard profile.

## Replacing standard filters

Standard filter names stay protected. A host or profile replaces one only by listing it:

```swift
let engine = try LiquidEngine(filters: [jekyllSort], replacingStandardFilters: ["sort"])
let jekyll = try LiquidExtensionProfile(name: "jekyll", filters: [jekyllSort, jekyllWhere],
                                        replacingStandardFilters: ["sort", "where"])
```

Every listed name must be a standard filter name supplied in `filters`, and a standard
name in `filters` that is not listed is still rejected. Only the written spelling is
replaced: replacing `escape` leaves its alias `h` standard. `replacedStandardFilters`
on the engine and the profile lists the replacements. A render that can reach a
replaced filter takes the asynchronous path, like any render with application filters.
The conformance lanes use the standard profile without replacements.

## Scope and qualification

Engine configuration belongs to the engine; profile filters belong to the profile a
template was parsed with. Templates parsed with the standard profile retain no callback
references and can be reused with differently configured engines. Each render
owns mutable scope, diagnostics, counters and budgets; explicit partials use the
same immutable filter configuration. The CLI does not discover or load callbacks.

The unchanged [1.0 consumer](../Examples/Consumer) qualifies source compatibility.
A separate [custom-filter consumer](../Examples/FiltersConsumer) uses only public
APIs. Fifteen pinned cases compare matching Ruby/Swift host callbacks, separately
from the 2,032 core reference checks. Swift configuration, conversion, admission,
failure, cancellation and isolation policies have dedicated public regression tests;
they do not increase the Shopify core conformance count.
