# Custom tags

Applications add tags through an extension profile (ADR 0004, new in 4.1). Templates
parsed with the profile can use the tags; templates parsed without it reject them as
unknown tags, so `.standard` templates parse and render exactly as before.

```swift
let shout = LiquidTag.block("shout") { call in
    try await call.renderBody().uppercased()
}
let greet = LiquidTag.inline("greet", markup: .arguments) { call in
    "Hello, \(try call.arguments.string(0))\(try call.arguments.string(named: "punct", default: "."))"
}
let profile = try LiquidExtensionProfile(name: "com.example.site", tags: [shout, greet])
let template = try LiquidTemplate("{% shout %}{% greet who, punct: '!' %}{% endshout %}",
                                  extensionProfile: profile)
let output = try await LiquidEngine().render(template, context: ["who": "Ada"])
// HELLO, ADA!
```

## Definitions

`LiquidTag.inline(_:markup:render:)` and `LiquidTag.block(_:markup:body:render:)` create a
`LiquidTagDefinition`. A block tag is closed by `end` plus its name. Names are lowercase
identifiers (`a-z`, digits, `_`); they may not start with `end` and may not be standard tag
names. `else`-like intermediate tags are not supported in 4.1.

The core parses the markup with the grammar the tag selects:

| Markup | Grammar | Available as |
| --- | --- | --- |
| `.none` | nothing; any markup is a syntax error | — |
| `.arguments` | filter-style: `a, b, name: value` | `call.arguments` |
| `.partialReference` | a bare path, a quoted string, or a path with `{{ }}` interpolation such as `{{ name }}.html`, then `name=value` pairs whose values are quoted strings or expressions | `call.partialName`, `call.arguments.named` |
| `.raw` | unparsed text | `call.markup` |

Block bodies are `.liquid` (parsed with the same syntax mode and profile, rendered by
`call.renderBody()`, as often as the tag wants) or `.raw` (the text up to the closing tag,
in `call.rawBody`). A raw body is not parsed as Liquid, but its `{{ }}` and `{% %}`
delimiters must still be balanced, and raw-body tags cannot be used inside `{% liquid %}`.

## The call

`LiquidTagCall` carries the evaluated arguments, the markup text, the partial name, the
raw body and a `LiquidFilterContext` (scope reads, expressions, `templateName`, limits;
see [Custom filters](CustomFilters.md#filter-context)). The call is not `Sendable` and is
valid only while the tag renders.

`renderPartial(_:assigning:scope:)` renders a partial through the render's template
source or registry:

- `.isolated` (the default) behaves like `render`: input variables and the assigned
  variables are visible, template locals are not, and nothing leaks out.
- `.shared` behaves like the standard `include`: the partial sees the scope, and its
  `assign`s stay visible afterwards. The tag closure itself cannot write variables.

## Replacing `include`

`include` is the only standard tag that can be replaced: list it in
`replacingStandardTags` and supply an inline tag of that name. A Jekyll-style include:

```swift
let include = LiquidTag.inline("include", markup: .partialReference) { call in
    try await call.renderPartial(call.partialName ?? "",
                                 assigning: ["include": .object(call.arguments.named)],
                                 scope: .shared)
}
let profile = try LiquidExtensionProfile(name: "jekyll", tags: [include],
                                         replacingStandardTags: ["include"])
// {% include greet.html name=page.title %}
```

## Guarantees

- Arguments, tag output and partials are charged to the render budget; bodies and
  partials count toward nesting and partial depth. Cancellation is checked before every
  tag call and after it.
- Throw `LiquidTagFailure` (or `LiquidCallbackFailure`) for a failure that diagnostic
  rendering recovers, reported as `Tag 'name' failed: …`. Other errors propagate.
- Inspection reports `customTagNames`, variables read by markup, literal partial
  references in `literalPartialNames` and interpolated ones through `hasDynamicPartials`.
  `hasOpaqueTags` is true when a tag takes `.raw` markup.
- Renders of templates whose profile has tags take the asynchronous path.
