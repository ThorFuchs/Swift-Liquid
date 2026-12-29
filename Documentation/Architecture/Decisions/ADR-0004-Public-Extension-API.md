# ADR 0004: Public extension API

- Status: accepted by the maintainer on 2026-12-24. Target: 4.1. Every part is additive.
- Amends: [ADR 0002](ADR-0002-Jekyll-Compatibility-Profile.md), decision 1. The core gains a
  public extension API instead of `package`-access hooks only, and `LiquidJekyll` is built
  on that public API.
- Issues: #85 (filter context), #86 (custom tags), #87 (replacing standard filters),
  #88 (typed filter arguments), #106 (public, composable profiles). Related: #107 (output
  sink), #108 (read-set hook), #109 (shared JSON filter).
- This record is the explicit scope decision that AGENTS.md requires for extensions.

## Context

Checked against 4.0.3 (`d18b879`):

- `LiquidExtensionProfile` is a struct with a private initializer and two values,
  `.standard` and `.closedSystemV1`. The parser compares the profile with `==` in two places.
- Templates are parsed in `LiquidTemplate.init(_:syntaxMode:extensionProfile:limits:)`,
  without an engine. Filters belong to the engine.
- `LiquidFilter` is a name plus a closure over input, positional and named arguments.
  The engine rejects invalid names, standard names and aliases, and duplicates.
- Custom filter input and output cross `FilterValueBridge`, which charges the shared value
  and byte budgets. `LiquidFilterFailure` is the only recoverable callback error.
- Tags are a fixed `switch`. Unknown names fail; `macro`, `extends`, `debug` and `load` are
  rejected explicitly.
- `LiquidTemplateInspection` has an internal memberwise initializer, so fields can be added.

Custom tags must be known at parse time, so they cannot belong to the engine.

## Decision

1. **Profiles are composable components.** `LiquidExtensionProfile` gains a public
   throwing initializer `init(name:tags:filters:replacingStandardTags:replacingStandardFilters:)`
   and `combining(_:)`.
   - Names are lowercase identifiers with dots (`jekyll`, `com.example.shop`);
     `standard` and `closedSystemV1` are reserved. A changed meaning needs a new name.
   - Combining is commutative, `standard` is neutral, and every collision (component name,
     tag name, filter name, replaced standard name) is an error when combining. Nothing
     overrides silently.
   - Equality compares the sorted component names.
   - Profile filters apply only to templates parsed with that profile; engine filters
     apply to all templates. The same name on both is an error when a render starts.
   - `closedSystemV1` becomes an ordinary component; system rendering requires
     `contains(.closedSystemV1)`.
2. **Filters get context and typed arguments.**
   - `LiquidFilterArguments` (positional and named values with typed accessors) and
     `LiquidValue.stringValue`, `int64Value`, `doubleValue`, `boolValue`, `arrayValue`,
     `objectValue`. Accessors never coerce between types; a wrong or missing argument
     throws `LiquidFilterFailure` and stays recoverable.
   - A second `LiquidFilter` initializer, `init(contextual:origin:body:)` (and
     `resolving(contextual:body:)`), receives `LiquidFilterContext`. The distinct first
     label is needed: overloads that differ only in the closure type are ambiguous for
     closures with unannotated parameters. `value(at:)` reads
     the template scope through the same bridge and budget, plus the reference time, limits,
     syntax mode and profile. Filters cannot write the scope. The context is valid only
     during the call.
   - Addendum (2026-12-24): the context also exposes `templateName`, the name of the
     template being rendered (the current partial, not the root), and evaluates Liquid
     expressions given as strings, prepared once per render and evaluated with extra
     bindings (`prepareExpression(_:)` for values, `prepareCondition(_:)` for conditions, `evaluate(_:binding:)`), for filters such as Jekyll's
     `where_exp`. Expressions use the template's syntax mode, the shared budget and
     cancellation, and read the scope only. Inspection cannot see them.
   - Paths use `LiquidFieldPath` (root plus `.key`, `.index` and `.dynamic` steps), shared
     with template analysis and render provenance; `value(at: [String])` stays as a
     convenience.
   - Provenance: the context exposes `inputOrigin`, `argumentOrigins` and
     `isRecordingOrigins`; a filter may return `LiquidFilterResult(value, origin:)` and
     declare `origin: LiquidFilterOriginBehavior` (`.unknown` by default,
     `.derivedFromArguments`, `.passthrough`). This ships with the context initializer.
3. **Standard filters are replaced only by name.** `replacingStandardFilters` on a
   profile or on `LiquidEngine` lists each replaced name. Every listed name must be a
   standard name supplied in `filters`; an unlisted standard name stays an error. Only the
   written spelling is replaced, not its aliases. The conformance lanes keep using
   `.standard` without replacements.
4. **Custom tags.** `LiquidTag.inline` and `LiquidTag.block` create `LiquidTagDefinition`s.
   - The core parses the markup with a grammar the tag selects: `.none`, `.arguments`,
     `.partialReference` (a path, then arguments, as in Jekyll's `include`) or `.raw`.
     Block bodies are `.liquid` (parsed with the same profile) or `.raw`.
   - Closures receive evaluated arguments, the filter context, and `renderBody()` or
     `renderPartial(_:assigning:as:)`, which run through the same renderer, limits,
     cancellation and template source or registry.
   - Standard tags cannot be replaced, except `include` with `replacingStandardTags`.
     The rejected platform tags stay rejected unless a profile defines the name.
   - Tags cannot write the outer scope in 4.1. Intermediate tags (`else`-like) are not
     supported in 4.1.
   - Addendum (2026-12-24, needed for Jekyll's `include`, which can still be dropped
     before 4.1): `renderPartial` takes `scope: .isolated` (the default, like `render`) or
     `.shared`, which renders the partial with exactly the standard `include` semantics, so
     an `assign` inside it is visible afterwards. The tag closure itself still has no write
     access to variables, and there is no API for arbitrary writes.
   - `LiquidTagFailure` is recoverable like `LiquidFilterFailure`.
   - Implementation notes (#86): closures receive one `LiquidTagCall` (arguments, markup,
     partial name, raw body, filter context, `renderBody()`,
     `renderPartial(_:assigning:scope:)`); `as:` was dropped because `assigning:` covers it.
     `.partialReference` accepts one `{{ }}` interpolation per path segment, as Jekyll's
     `include` does; the lexer admits it only in tags of that markup kind. A `.raw` body
     must still be lexically balanced and is not available inside `{% liquid %}`.
     `.isolated` behaves exactly like `render`, so input variables stay visible.

## Guarantees

- Inspection reports variables and filters from tag markup, literal partial references in
  `literalPartialNames`, and interpolated ones through `hasDynamicPartials`. New fields:
  `customTagNames` and `hasOpaqueTags` (a tag with `.raw` markup).
- Arguments, context reads, results and tag output are charged to the shared budget.
  Bodies and partials count toward nesting and partial depth. Cancellation is checked
  before every callback and after every suspension and never becomes a recovered error.
- Context reads, tag markup variables and `renderPartial` report to the read-set hook;
  tag output reaches the output sink only through the core.
- Templates with `.standard` render exactly as before.

## Swift language features

- Parameter packs allow a typed closure initializer without a new dependency, for
  positional arguments only.
- Callbacks become explicitly `@concurrent` (#91).
- Macros (`@LiquidFilter`, `@LiquidTag`, `@LiquidExtension`, later `#liquid`) need
  swift-syntax. A clean release build of a macro package took 5 min 35 s with Swift 6.4.2
  on Linux, because prebuilt swift-syntax was not used. Behind a package trait with
  `condition: .when(traits:)`, a consumer without the trait does not resolve swift-syntax.
  Maintainer decision (2026-12-24): macros ship in 4.2 behind a package trait `Macros`
  that is off by default, after the hand-written API of 4.1 has settled. swift-syntax
  joins the dependency allow-list only under that trait. `LiquidJekyll` does not use
  the macros (#112). `#liquid` belongs to typed templates in 4.3.
  Update 2026-12-26: 4.2 ships layouts and typed templates without the macros; the
  `Macros` trait and `#liquid` follow in a later 4.x minor release.

## Amendment: extension macros (#112, released in 4.3)

- Product `LiquidMacros` with `@LiquidFilter`, `@LiquidTag` and `@LiquidExtension`. The
  module and its compiler plugin `LiquidMacroPlugin` are empty without the `Macros` trait;
  every swift-syntax product carries `condition: .when(traits: ["Macros"])`. Checked with
  SwiftPM 6.4.2 on Linux and macOS: a consumer without the trait, even one that imports
  `LiquidMacros`, does not resolve swift-syntax. The repository itself pins swift-syntax in
  its `Package.resolved` like the Jekyll packages, so a clone checks it out, but builds it
  only with the trait. The allow-list (`Scripts/package_boundary.py`)
  admits `SwiftSyntaxMacros` and `SwiftCompilerPlugin` for the plugin and
  `SwiftSyntaxMacrosGenericTestSupport` for `LiquidMacroTests`, under that trait only.
- A function's signature is the definition: the first unlabeled parameter of a filter is
  its input, further unlabeled parameters are positional arguments, labeled ones are named
  arguments (label in snake_case), defaults and optionals make arguments optional, and a
  `LiquidFilterContext` or `LiquidTagCall` parameter is injected. Types map without
  coercion to `LiquidValue`, `String`, `Int64`, `Double`, `Bool`, `[LiquidValue]`,
  `LiquidObject` and their optionals; `Int` is a compile-time error because Liquid integers
  are `Int64` on every platform (ADR 0003). The default Liquid name is the Swift name in
  snake_case.
- Generated code calls only public `Liquid` API: argument count and names are checked with
  `rejectExtraPositional(beyond:)` and `rejectUnknownNamed(_:)`, failures throw
  `LiquidFilterFailure`. `@LiquidExtension` adds `filters`, `tags` and
  `profile { get throws }`.
- Name rules (filter grammar, reserved spellings, standard filters and tags, profile names)
  and duplicates are compile-time errors. The macro's copies of the core's tables are
  compared with the core in `LiquidMacroTests`.
- Generated code is plain Swift and builds wherever `Liquid` builds, including WASI; the
  plugin itself runs on the build host only. CI runs the `macros` lane on Linux.

## Order

1. #88 typed arguments and `LiquidValue` accessors.
2. #85 filter context, with provenance and `LiquidFieldPath`.
3. #106 public, composable profiles with filters, together with #87.
4. #86 custom tags, `include` replacement and the new inspection fields.
5. #109 the shared JSON filter as the first ready-made component.

#90 (options struct) should land before or with step 3, so renders do not gain overloads twice.

## Consequences

- AGENTS.md "Extensions require an explicit scope decision" is satisfied for this API.
- The public API check gains a 4.1 baseline that admits only additions to
  `Documentation/PublicAPI-4.0.0.json`.
- Each step needs public consumer tests, collision and replacement regressions,
  inspection and dependency tests with custom tags, limit and cancellation tests, and a
  measurement that templates without extensions do not get slower.
