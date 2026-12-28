# Changelog

## Unreleased (5.0)

- Breaking (#103): field-read inspection lists `layout` and `embed` calls in
  `partialCalls`, in source order with the other calls. `LiquidPartialCall.Kind` gains
  `.layout` and `.embed`, and `LiquidPartialCall.filledSlots` names the blocks such a
  call fills (empty for `render` and `include`). `layoutCalls` and `LiquidLayoutCall`
  remain as deprecated views. Code that treats every partial call as `render` or
  `include` now also sees layout and embed calls.

- Template contracts in reports (#103): `LiquidDiagnosticCode` gains one case per
  contract rule (`contractMissingArgument` = `liquid.contract.missing_argument`, and so
  on for all 16 rules, including `unknown_slot`, `undeclared_part` and `unused_part`).
  `LiquidContractFinding.Rule.diagnosticCode` names the code, and
  `LiquidContractFinding.issue` returns the finding as a `LiquidIssue` in the
  `inspection` phase with its exact range, so contract findings and render diagnostics
  can be listed together. A rule created from another identifier has no code. A
  `switch` over `LiquidDiagnosticCode` outside Swift-Liquid already needs
  `@unknown default` (#98).

- Breaking (#99, step 3): filters, tags and host callbacks report a recoverable failure
  with one type, `LiquidCallbackFailure`. `LiquidFilterFailure` and `LiquidHostFailure`
  remain as deprecated aliases. A callback failure now recovers in every callback kind;
  in 4.x a host failure thrown from a filter (or the reverse) propagated unchanged.

- Breaking (#99, step 2): every known Liquid failure is a `LiquidError`. The report API
  throws `LiquidError` (`LiquidOperationFailure` remains as a deprecated alias).
  `LiquidJSONError` becomes code `invalidJSON` with `jsonPointer`, `jsonByteOffset`,
  `line` and `column`; `LiquidSystemError` becomes code `systemUnavailable` (with
  `systemProperty`) or `LiquidError.incompatibleProfile`; the template source and cache
  errors become `templateNotFound`, `templateCacheFull`, `unreadableTemplateDirectory`,
  `templateFileTooLarge`, `templateFileNotUTF8` and `tooManyTemplates`. New diagnostic
  codes `invalidJSON` and `systemUnavailable`. Only Swift-Liquid creates errors with a
  source, resource, JSON Pointer or byte count; the memberwise initializer is no longer
  public, so a callback cannot claim a location.

- Breaking (#99, step 1): `LiquidError` is a struct with `code`, `phase`, `message`,
  `source`, `resource`, `jsonPointer`, `bytesWritten`, `line` and `column`, and
  `issue` returns it as a `LiquidIssue`. The 4.x cases stay as static constructors,
  so throwing and equality checks compile unchanged; `catch LiquidError.syntax(...)`
  becomes `catch let error as LiquidError where error.code == .syntax`. Parser lines
  are never turned into a verified `source`. See [Errors](Documentation/Errors.md).

- Breaking (#101): filter, tag, host and template-source callbacks are
  `nonisolated(nonsending)` (SE-0461), and the Swift-Liquid targets build with
  `NonisolatedNonsendingByDefault`. Callbacks no longer hop to the global executor.
  Closures and `@concurrent` functions still convert; a stored `@Sendable` closure
  whose parameter is not Sendable, or a client helper that receives the filter context,
  needs `nonisolated(nonsending)`. See [Custom filters](Documentation/CustomFilters.md).
  The five changed 4.0.0 initializers are recorded in
  `Documentation/PublicAPI-5.0-Removals.json`.

- Breaking (#98): the public enums that will gain cases are marked with SE-0487
  `@nonexhaustive`, among them `LiquidDiagnosticCode`, `LiquidSyntaxMode`,
  `LiquidResource`, `LiquidOperationPhase`, `LiquidSourceID`, `LiquidComposition`,
  `LiquidExecutionPolicy`, `LiquidSystemError`, the tag and origin enums
  and the kinds in field-read inspection. A `switch` over them outside Swift-Liquid
  needs `@unknown default`; new cases then no longer break clients. Data enums whose
  completeness clients rely on stay exhaustive: `LiquidValue`, `LiquidSystemValue`,
  `LiquidHostIndexKey`, `LiquidHostNodeResult`, `LiquidHostArrayElement`,
  `LiquidFieldPath.Step` and `LiquidContractCheck.Severity`.

- Breaking (#100): Swift-Liquid requires Swift-JSON 2 (`from: "2.0.0"`). The 4.x range
  `1.14.0..<3.0.0` and its compatibility shims are gone, and so is the separate
  `swift-json-2` CI lane, because every lane now resolves Swift-JSON 2.

- Breaking (#97): the 22 render overloads deprecated in 4.1 are removed from the public
  API: `renderWithDiagnostics`, `renderWithMetrics`, `renderWithDiagnosticsAndMetrics`,
  `renderLocatingFailures`, and the `render` overloads taking `hostObjects:`,
  `partialSources:` or a raw root with `registry:`. Their result types
  `LiquidRenderResult`, `LiquidMeasuredRenderResult`, `LiquidRenderFailure` and
  `LiquidDiagnostic` are removed with them. Use `renderReport(_:context:options:)`:
  `.recover` for diagnostics, `collectMetrics: true` for metrics, `hostObjects:` and
  `composition:` for host roots and partials. `LiquidValue(json:)`, deprecated since 4.0,
  is removed; use `LiquidValue(parsing:)`. The three render shortcuts stay. The removed
  overloads remain as `@_spi(LiquidTools)` for the repository's own tests, conformance
  adapter and benchmarks; they are not public API and not documented. Each
  removal is recorded in `Documentation/PublicAPI-5.0-Removals.json`, which the
  documentation lane checks against the 4.0.0 baseline.

## Unreleased (4.3)

- Extension macros (#112, additive, ADR 0004 amendment): the new `LiquidMacros` library
  adds `@LiquidFilter`, `@LiquidTag` and `@LiquidExtension`, which turn a function's
  signature into a filter or tag definition and collect them into an extension profile.
  Wrong argument types, invalid or standard names and duplicates are compile-time errors.
  The macros need the `Macros` package trait, which is off by default: without it,
  swift-syntax is neither resolved nor built. See [Extension macros](Documentation/Macros.md).

- Downstream check (CI only): the known consumers are pinned at their current heads, and
  the second Swift-Liquid-Vapor line (`vapor4`) and Swift-Diagram-Engine join the matrix
  (the job installs `pkg-config`, `libharfbuzz-dev` and `libfreetype-dev` for the latter).
  Each pin keeps the commit it replaced; `check_downstream.py <name> --previous` reproduces
  an earlier run, and every receipt records the branch, commit and pin it checked.

- Preparing for 5.0 (additive): `Error.liquidIssue` reads every Liquid error type
  as one `LiquidIssue`, which gains `jsonPointer` and `bytesWritten`. The open public
  enums (`LiquidError`, `LiquidSystemError`, `LiquidDiagnosticCode`, `LiquidSyntaxMode`,
  `LiquidOperationPhase`, `LiquidResource`, `LiquidSourceID`, `LiquidSourceExtent`,
  `LiquidComposition`, `LiquidExecutionPolicy`) are marked `@nonexhaustive(warn)`
  (SE-0487): an exhaustive `switch` in a client package now warns; add
  `@unknown default:`. Builds that treat warnings as errors see this as an error.
  A new CI lane compares the public API with 4.2.0. See
  [Migrating to 5.0](Documentation/Migrating-to-5.0.md).

- Report rendering for closed system templates (#129, additive):
  `LiquidEngine.renderReport(_:environment:registry:options:)` and its `into:` sink
  variant render a `closedSystemV1` template with a resident environment and an exact
  registry, with the report options of the other routes: diagnostics and recovery,
  metrics, output origins, read sets, parts and output sinks. The registry is the
  composition; other compositions and host objects are refused. See
  [Report rendering](Documentation/ReportRendering.md#closed-system-templates).

- Typed-template contracts know layouts and parts (#110 follow-up, additive):
  `checkContract` checks `layout` and `embed` arguments like `render` arguments
  (an `embed` also reports missing required arguments), reports blocks a call fills
  that the called template does not declare with `@slot` (`contract.unknown_slot`), and
  reads `@part name - text` into `LiquidTemplateContract.parts` with the rules
  `contract.undeclared_part` and `contract.unused_part`. Field-read inspection gains
  `layoutCalls` (`LiquidLayoutCall`: kind, name, arguments, filled slots);
  `partialCalls` is unchanged. `liquid inspect contract` lists parts. `@part` lines
  were plain annotations before.

- Fixed: with an exact registry composition, read sets and output origins lost the
  paths of `render` and `include` arguments, so reads inside such partials were
  missing and their output reported an unknown origin. The other compositions were
  not affected.

## [4.2.1](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.2.1) — 2026-12-27

- Fix output origins with the `layouts` profile (#142): a page with `{% layout %}`, an
  `{% embed %}` call and `{{ block.super }}` each collapsed to one segment of unknown
  origin. Segments now point to the layout, page or embed template they come from,
  layout and embed arguments keep their value origins, and each segment carries the
  call site. `LiquidReadSet.layouts` now lists the layouts a render used. Output is
  unchanged. Released without controlled timing runs; see the
  [4.2.1 release notes](Documentation/Releases/4.2.1.md).

## [4.2.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.2.0) — 2026-12-27

- Structured rendering with parts (ADR 0006, #104, additive): the opt-in profile
  `LiquidExtensionProfile.parts` adds `{% part name, key: value %}…{% endpart %}`. The
  output does not change; `LiquidReportOptions(recordParts:)` makes
  `LiquidRenderReport.parts` list the named parts in output order, across partials,
  layouts and embeds, with attributes, text and parent. `LiquidPart.json` projects a part
  to JSON. Parts are refused inside `capture`, `ifchanged`, application tags and
  `block.super` content. Inspection gains `partNames` and `hasDynamicPartNames`. The
  profile name `parts` is now reserved. See [Structured rendering](Documentation/Parts.md).

- Layouts and slots (ADR 0005, #102, additive): the opt-in profile
  `LiquidExtensionProfile.layouts` adds `{% layout %}`, `{% block %}` with
  `{{ block.super }}`, and `{% embed %}` for slots. Shared syntax matches LiquidJS.
  Inspection gains `layoutName` and `blockNames`; layout and embed names count as
  partial references. The profile name `layouts` is now reserved. Templates without the
  profile are unchanged. See [Layouts and slots](Documentation/Layouts.md).

- Typed templates, additive part (#110): `{% doc %}` blocks become a checkable input
  contract. `LiquidEngine.inspectContract` reads Shopify LiquidDoc `@param` declarations
  (plus `[name=default]` and `@slot`), `LiquidEngine.checkContract` checks the template
  and its `render` calls against contracts and host JSON Schemas for named types,
  `LiquidTemplateContract.jsonSchema` exports the inputs. New commands
  `liquid check` (exit 9 on contract errors) and `liquid inspect contract`, and the
  build-tool plugin `LiquidContractCheck`. Schemas are compiled and validated with
  Swift-JSON's `JSONSchema` product, now a dependency of the `Liquid` target (ADR-0001
  amendment). No change to parsing or rendering; see
  [typed templates](Documentation/TypedTemplates.md).

- Finished `liquid` programs for macOS arm64 and Linux arm64 and x86_64 (tooling only):
  `Scripts/package_cli.py` packs them and the `CLI programs` workflow installs them on
  fresh systems. `Scripts/notarize_cli.py` signs and notarizes the macOS program on the
  maintainer's Mac. No change to the library or the program itself; see
  [Finished programs](Documentation/CLI.md#finished-programs).

- Faster rendering of already parsed templates (#95, internal): variable scopes with up
  to eight names and engine records (`forloop`, `tablerowloop`, layout `block`, hash
  literals) no longer hash on every access; `forloop` fields are rewritten by position.
  Loops render about 6 % and tables about 5 % faster. Output is unchanged.

- Less fixed work per parse for small templates (#96, internal): text runs are framed in
  one pass, AST validation needs no stack for leaf nodes and the line index is no longer
  copied. Parsing plain text takes about 15 % less time, other small templates 2 % to
  6 % less. Output, diagnostics and limit charges are unchanged.

## [4.1.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.1.0) — 2026-12-26

- LiquidJekyll (ADR 0002): a second library product behind the `Jekyll`
  package trait with Jekyll 4.4.1's tags (`include`, `include_relative`, `link`,
  `post_url`, `highlight`) and filters, and GitHub Pages' `markdownify`, built on the
  public extension API with Swift-GFM 1.4.0 and Swift-Highlight 1.16.0. A package that
  uses only `Liquid` resolves neither. New CI lane `jekyll`; see
  [LiquidJekyll](Documentation/Jekyll.md).
- Report rendering admits application extension profiles (additive): `renderReport` used to
  require the standard profile, so templates with custom tags or profile filters could not
  use output sinks, read sets or output origins. The closed system profile stays rejected.
- Record [ADR 0004](Documentation/Architecture/Decisions/ADR-0004-Public-Extension-API.md),
  the public extension API for 4.1: composable extension profiles, filter context, typed
  filter arguments, explicit replacement of standard filters and custom tags (#85 to #88, #106).
- Typed filter arguments (#88, additive): `LiquidFilterArguments` wraps the positional and
  named arguments a filter receives and reads them with `string(_:)`, `int(_:)`,
  `double(_:)`, `bool(_:)`, their `default:` variants, named variants and
  `rejectUnknownNamed(_:)`. `LiquidValue` gains `stringValue`, `int64Value`, `doubleValue`,
  `boolValue`, `arrayValue`, `objectValue` and `isNull`. Accessors never coerce between
  Liquid types; a missing or mistyped argument throws `LiquidFilterFailure`, so diagnostic
  rendering recovers it like any other filter failure.
- Public, composable extension profiles (#106, additive): `LiquidExtensionProfile(name:filters:replacingStandardFilters:)`,
  `combining(_:)`, `contains(_:)`, `componentNames`, `filterNames` and `replacedStandardFilters`. Profile
  filters apply only to templates parsed with the profile; collisions fail when combining or when a
  render starts, never silently. `closedSystemV1` is a combinable component, and closed-system
  rendering requires `contains(.closedSystemV1)`.
- Replacing standard filters by name (#87, additive): `LiquidEngine(filters:replacingStandardFilters:...)`
  and the profile parameter of the same name. Unlisted standard names stay rejected; only the written
  spelling is replaced, so `h` stays standard when `escape` is replaced.
- Filter context (#85, additive): `LiquidFilter(contextual:origin:body:)` and
  `LiquidFilter.resolving(contextual:body:)` receive `LiquidFilterArguments` and a
  `LiquidFilterContext` with `value(at:)` (a `LiquidFieldPath` or root plus keys),
  `prepareExpression(_:)`, `prepareCondition(_:)`, `evaluate(_:binding:)`, `templateName`,
  `referenceTime`, `limits`, `syntaxMode`, `extensionProfile` and the recorded
  `inputOrigin`/`argumentOrigins`. Reads and evaluation share the render budget and cannot
  change the scope; the context is valid only during the call.
- Custom tags (#86, additive): `LiquidTag.inline` and `LiquidTag.block` create tag definitions
  for `LiquidExtensionProfile(name:...tags:replacingStandardTags:)`. Markup grammars `.none`,
  `.arguments`, `.partialReference` (Jekyll-style path with `{{ }}` interpolation and
  `name=value` parameters) and `.raw`; bodies `.liquid` or `.raw`. `LiquidTagCall` offers the
  evaluated arguments, the filter context, `renderBody()` and
  `renderPartial(_:assigning:scope:)` with `.isolated` (like `render`) or `.shared` (like
  `include`) scope. `include` can be replaced. Inspection adds `customTagNames` and
  `hasOpaqueTags`. `LiquidTagFailure` recovers like `LiquidFilterFailure`. See
  [Custom tags](Documentation/CustomTags.md).
- Opt-in JSON filter (#109, additive): `LiquidFilter.json(named:indentation:)` writes its input
  as JSON in key order, for consumers such as Jekyll's `jsonify` or a `to_json`. `json` stays
  a non-standard name.
- Downstream check (#118, CI only): the `Downstream packages` workflow builds and tests
  Swift-Content-Collections, Swift-Liquid-Vapor and Swift-Liquid-Hummingbird at reviewed
  commits against the current checkout (`Scripts/check_downstream.py`, Linux). It runs on main
  and on pull requests that touch the sources or manifest, and blocks the release checklist,
  not the pull request.
- Realistic examples and host performance guidance (#92, documentation): the site gallery
  gains a blog index rendered into a layout and a welcome e-mail (subject, plain text and HTML)
  built from Encodable models; the Limits and concurrency guide gains a Host performance section
  (parse once, keep the engine, parse off the main actor, share constant context, opt-in costs).
- `render` is explicitly `@concurrent` (#91, source compatible): every public `render`,
  `renderWithDiagnostics`, `renderWithMetrics`, `renderWithDiagnosticsAndMetrics`,
  `renderLocatingFailures` and `renderReport` entry point runs on the global concurrent executor,
  as it already did because the package does not enable `NonisolatedNonsendingByDefault`. The
  attribute keeps that behaviour when the feature becomes the default; callback types change in 5.0.
- One complete render entry point (#90, deprecations only): `renderReport(_:context:options:)`
  with `LiquidReportOptions` covers every combination of partials (`.parsed`, `.lazySources`,
  `.exactRegistry`), host objects, recovery (`policy: .recover`), metrics (`collectMetrics`),
  output origins and read sets. Three plain shortcuts that return a `String` stay:
  `render(template:context:templates:syntaxMode:)`, `render(_:context:templates:)` and
  `render(_:context:registry:syntaxMode:)`, plus the closed-system `render(_:environment:registry:)`.
  The other 22 overloads (`renderWithDiagnostics`, `renderWithMetrics`,
  `renderWithDiagnosticsAndMetrics`, `renderLocatingFailures`, the host-object and
  source-resolver `render` variants and the source-root registry `render`) are deprecated with a
  message naming the `renderReport` options to use; they keep working and are removed in 5.0.
  Migration: a report's diagnostics are `LiquidIssue` values and a known terminal failure is a
  `LiquidOperationFailure`; source roots are parsed first with `LiquidTemplate(_:syntaxMode:)`.
- Template sources and a template cache (#89, additive): `LiquidTemplateSource` supplies template
  text by name (`async`), `LiquidMemoryTemplateSource` wraps a dictionary, and the
  `LiquidTemplateCache` actor parses templates on first use and keeps them.
  `registry(for:)` loads a root's literal partial references ahead of the render and returns an
  exact `LiquidTemplateRegistry`, so renders keep the exact-registry guarantees and never call the
  source mid-render. Concurrent requests share one load; failures are not cached;
  `invalidate(named:)` and `invalidateAll()` drop entries.
  `LiquidDirectorySource` (not on WASI) is an opt-in source for `.liquid` files below one directory,
  with the rules both web adapters use: relative names with `/`, no hidden components, no `..`, no
  symbolic links, a file size bound and checked UTF-8. It is the library's only file access and runs
  only when a host creates it (maintainer decision 2026-12-25).
- `LiquidEngine.inspectFieldReads` reports every read expression of a
  template with its path, UTF-8 source range, role and binding (input, local,
  maybe local, loop variable), plus local bindings and partial calls with their
  parameter mappings. Parser nodes now keep their source spans for this.
  See [Template inspection](Documentation/Inspection.md#field-reads).
- Opt-in output origins. `LiquidReportOptions(recordOrigins:)` returns a
  `LiquidOriginMap` naming the template range and input paths
  (`collections.posts[1].title`) of every output range, through loops, assign,
  capture, filters and partials. Without it, output and render paths are
  unchanged. Custom filters declare origins with `LiquidFilter(_:origin:body:)` or
  `LiquidFilter.resolving(_:body:)`; undeclared ones report unknown. See
  [Report rendering](Documentation/ReportRendering.md#output-origins).
- Output sinks. `renderReport(_:context:options:into:)` writes the output to a
  `LiquidOutputSink` (`LiquidStringSink` included). If a render fails after writing,
  the sink keeps what it received and `LiquidOperationFailure.bytesWritten` says
  how much. See [Output sinks](Documentation/ReportRendering.md#output-sinks).
- Read sets. `LiquidReportOptions(recordReads:)` returns a `LiquidReadSet` with
  the values, enumerations, missing paths, partials and reference time a render
  read, plus opaque custom filters and host objects, for incremental builds. See
  [Read sets](Documentation/ReportRendering.md#read-sets).
- Release notes draft and trial run (#117): see
  [4.1.0 release notes](Documentation/Releases/4.1.0.md).

## [4.0.3](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.3) — 2026-12-25

- Reference moves to Ruby Liquid 5.14.1 (`Shopify/liquid@8e5f124`). Behavior change
  in strict2 only: a recovered error inside a blank tag (`assign`, or an `if`,
  `unless` or `for` whose body renders nothing) no longer writes its
  `Liquid error …` text into the output, as in lax and strict. The diagnostic is
  still recorded and the raising `render` still throws. This follows Ruby
  Liquid 5.14.1 (3a7aaec), which reverted the strict2 exception of 5.14.0. The
  5.14.1 tokenizer change for invalid UTF-8 needs no change: Swift strings are
  valid UTF-8 and the CLI already rejects invalid input bytes (exit 3).
- `liquid-spec-reviewed` (pin 84bf25e): 4,735 matches and eight reviewed conflicts.
  The four strict2 blank-tag conflicts now match; seven liquid-spec cases still
  expect the 5.14.0 strict2 error text and fail on Ruby Liquid 5.14.1 the same
  way. The Ruby comparison in the README was measured again against 5.14.1. See the
  [4.0.3 release notes](Documentation/Releases/4.0.3.md); released from `release/4.0.x`.

## [4.0.2](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.2) — 2026-12-21

- Swift-JSON `"1.14.0"..<"3.0.0"`: applications on Swift-JSON 2 can use Swift-Liquid
  (maintainer decision, 2026-12-20). The committed pin stays 1.14.0.
- With Swift-JSON 2, an encoded `Double` keeps its float identity through
  `JSONNumber.isFloatingPoint` (`LiquidValue(encoding: 2.0)` is `2.0`, not `2`), and
  a cancelled JSON parse or encode throws `CancellationError` as documented instead
  of `LiquidJSONError`. Behavior with Swift-JSON 1.x is unchanged.
- New required Linux CI lane `swift-json-2` builds and tests against the newest
  admitted Swift-JSON 2 release. See the [4.0.2 release notes](Documentation/Releases/4.0.2.md).

## [4.0.1](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.1) — 2026-12-21

- Performance: small templates parse faster. Reserved keywords are recognized by
  length first, filters are classified with one table lookup, tag headers compare
  words on bytes, the source buffer shares one storage reference, small tapes and
  validation stacks allocate once, validation polls cancellation every 64 items,
  and inspection walks expressions without temporary arrays. Parse plus inspection
  is about 28% faster than 4.0.0, small templates 11–15%, a render with a source
  partial about 11% (Linux development measurements; see the
  [4.0.1 release notes](Documentation/Releases/4.0.1.md)). Output, inspection
  results and diagnostics are unchanged; no API changes.

## [4.0.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.0) — 2026-12-20

- Matched timing qualification builds the candidate with the pinned 1.3.0
  benchmark manifest whose platform line comes from the candidate tree (macOS 15
  since 4.0); every other manifest byte and the harness stay pinned, and the
  adapted manifest's SHA-256 is retained with the comparison.
- Swift-JSON minimum `from: "1.14.0"` (resolved `6fd0cd1`) in the root, every
  example consumer and tool. 1.14.0 parses JSON about 20x faster than 1.13.0, so
  `liquid render --data` and `LiquidValue(parsing:)` are back at 3.0 speed or better.
- Performance: parsing no longer walks the finished template twice to collect
  the filter names it calls; the compiler's validation walk records the
  application (non-standard) filter names instead. This removes a parse slowdown
  of about 20–40% that the synchronous render path had introduced.
- Performance: renders that reach no application filter and no host object
  run on a synchronous copy of the renderer, generated from the async source by
  `Scripts/generate_sync_renderer.py`, so they skip the per-call task frames of
  async code. Application filters that a template never calls no longer slow it
  down. Cancellation is checked every 64 evaluation steps on that path, partial
  maps are no longer copied per render, assignments no longer copy their scope,
  `for` loops update one `forloop` record per iteration instead of building a
  new one, filters are classified when the template is parsed instead of on
  every call, and `truncate` stops counting a long input once it passes the
  limit. Output is byte-identical; table and blog render about 1.5x and loops
  about 1.3x faster than the typed-value stage alone.
- Performance: the renderer evaluates templates on a typed internal value
  (`RuntimeValue`, an enum of Liquid's value kinds plus the host and system forms)
  instead of `Any`, so lookups, comparisons, filters and loops switch on a tag
  instead of probing dynamic casts. Small context objects are searched without a
  per-render hash index, `sort` with a property reads each element's key once,
  and `replace`, `remove` and `contains` search UTF-8 bytes instead of going
  through Foundation. Output is byte-identical; the blog workload renders about
  2.4x and the table workload about 2.3x faster than before this change.
- Performance: `truncate` slices by scalar index instead of rebuilding the
  string scalar by scalar, and `truncatewords` cuts words on UTF-8 bytes and stops
  after the first word beyond the limit. Renders without system values skip the
  system-value cast on every value, and partial sources are admitted by byte
  count instead of a per-byte walk. Same output; blog workload about 1.2x.
- Removed unreachable renderer code for `json`, `slugify`, `raw`, `limit` and
  `offset` (#71). None of them is a Shopify Liquid 5.14.0 standard filter, so the
  renderer never reached these branches: like any unknown filter they leave the
  input unchanged, fail with `strictFilters: true`, and can be registered as
  application filters (for example a `json` filter built on Swift-JSON's
  `JSONWriter`). Behavior is unchanged; new tests pin this contract. Internal
  unknown-filter suggestions now come from the standard filter list.

- Security: `times` and `modulo` no longer terminate the process on Linux when
  the decimal product of two very small floats (for example `1e-65 | times: 1e-65`)
  falls below Foundation `Decimal`'s exponent range; such products use binary
  arithmetic. Foundation trapped instead of reporting underflow.
- Performance: `plus`, `minus` and `times` on floats compute the exact decimal
  result in integers and round it once to the nearest Double, instead of
  building Foundation `Decimal` values from strings and printing the result back
  (the Foundation route remains for operands it alone can represent). Dates in
  the ISO 8601 / RFC 3339 shapes `YYYY-MM-DD[THH:MM[:SS[.f]]][zone]` are read
  without the regex grammar. Both give the same results as before; tests compare
  the two routes. Render time: `date` workload 3.1x, table 1.23x, blog 1.18x.
  No API change.

- Performance: dotted variable paths such as `row.price` or `forloop.index`
  resolve straight from the parsed expression instead of joining, re-splitting
  and hashing a path string on every evaluation, and object lookups no longer
  try a failing Foundation-bridged dictionary cast first. Profiling with `perf`
  showed variable lookup at 21-29 % of render time; it is now about 6 %.
  Render time on the Ruby comparison workloads: blog 1.22x, table 1.33x,
  loop 3.4x faster. Output is unchanged. No API change.

- Add a reproducible same-machine comparison with Shopify's Ruby Liquid 5.14.0
  (`Tools/RubyComparison`, `Scripts/compare_with_ruby.py`, manual
  `ruby-comparison.yml` workflow on Ubuntu 24.04) and show its compatibility and
  performance charts in the README. Results keep every raw sample, tool versions
  and conformance digests. No runtime or API change.
- Build the liquid-spec adapter on Linux and on the 4.0 Int64 value domain again;
  `liquid-spec-reviewed` reports 4,738 matches, five reviewed reference conflicts,
  369 non-executions and zero unexpected failures on the current source.
- Security: `escape`, `h` and `escape_once` escape on UTF-8 bytes like Shopify
  Liquid, so combining marks can no longer shield `&`, `<`, `>`, `"` or `'`
  ([GHSA-fg9p-7wh7-5h5r](https://github.com/ThorFuchs/Swift-Liquid/security/advisories/GHSA-fg9p-7wh7-5h5r),
  fixed in 3.0.1). `escape_once` keeps Shopify's entity set.
- Refresh developer guides, DocC navigation, CLI migration, security reporting and
  source-bound platform/conformance documentation. No runtime or API change.
  The published 3.0.0 source and its qualification remain bound to the original tag.
- Repository hygiene: replace personal local paths in retained API review evidence
  with placeholders (hash mapping in `Documentation/Architecture/PublicSurface/REDACTIONS.md`)
  and reject personal home directories in tracked files during the public check.
  Add `.editorconfig`, grouped monthly Dependabot proposals for workflow actions
  and a supported-versions table in SECURITY.md. Strip trailing spaces from
  library sources and rename the historical 1.1 roadmap to `Roadmap-1.1.md`.
  No runtime or API change.
- Run the native lane on every pull request and `main` push on Ubuntu 24.04 x86_64
  with the digest-pinned Swift 6.4.2 image; `Repository correctness` now requires it.
- Move completed performance investigations, earlier release roadmaps and closed
  conformance reviews (LQ1-R2 to R6, U4-Q) to `Documentation/Records/` with an
  index, so the documentation root holds current guides and process documents.

- Record [ADR 0001](Documentation/Architecture/Decisions/ADR-0001-Swift-JSON-Core-Dependency.md):
  Swift-JSON becomes the core JSON foundation in 4.0.0, with macOS 15, iOS 18,
  tvOS 18, watchOS 11 and visionOS 2 floors. It supersedes the E5 companion-bridge study. No 3.x code change.
- Record [ADR 0002](Documentation/Architecture/Decisions/ADR-0002-Jekyll-Compatibility-Profile.md):
  a Jekyll compatibility profile ships as a second library product (in 4.1 per decision D10),
  `LiquidJekyll`, built on Swift-GFM and Swift-Highlight. No 3.x code change.
- Plan the [4.0 work packages](Documentation/Architecture/Decisions/Swift-Liquid-4.0-Work-Packages.md),
  including WebAssembly (WASI) qualification.
- Record [ADR 0003](Documentation/Architecture/Decisions/ADR-0003-Platform-Independent-Integer-Domain.md):
  from 4.0.0 the Liquid integer domain is `Int64` on every platform. A WASI trial build
  showed that `Int` is 32 bits wide on `wasm32`, as it is on watchOS `arm64_32` devices.
  No 3.x code change.
- **4.0 (breaking):** Liquid integers are `Int64` on every platform (WP14, ADR 0003).
  `LiquidValue.integer`, `LiquidHostIndexKey.integer` and integer `LiquidHostNode`
  values take `Int64`. On 32-bit `wasm32` and watchOS `arm64_32`, arithmetic past
  `Int32.max`, 64-bit literals and dates after 2038 now render as they do on 64-bit
  hosts, and integer `size` is 8 everywhere. Results on 64-bit hosts are unchanged.
- **4.0 (breaking):** the root package depends on Swift-JSON (`JSON` product only,
  `from: "1.13.0"`, the WP0 release) and the platform floors
  rise to macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2 (WP1, ADR 0001).
  `Package.resolved` is committed. The public and installation gates enforce an exact
  dependency allow-list, the archive lane fails if a clean extraction resolves other pins,
  and the platforms lane builds at the new floors. Examples and tools require macOS 15;
  `Tools/SchemaQualification` moves to Swift-JSON 1.13.0. No behavior change yet.
- **4.0 (breaking):** JSON input runs on Swift-JSON (WP2, ADR 0001, decision D9).
  `LiquidValue(parsing:limits:numbers:)` reads `String`, `Data` or `[UInt8]`;
  `LiquidValue(_:numbers:)` and `JSON(_:limits:)` convert between `JSON` and `LiquidValue`.
  Under the standard `LiquidJSONNumberPolicy`, a number spelled without a fraction or
  exponent must fit `Int64`, and a fraction or exponent becomes the nearest finite
  `Double`. **Integers outside `Int64` now throw instead of becoming `Double`**; choose
  `.nearestDouble` for the 3.0 behavior. `LiquidJSONError` adds `line`, `column` and a
  JSON Pointer for rejected values. `LiquidValue(json:)` is deprecated and forwards to
  the new parser; the `liquid --data` option uses it too. The private 3.0 reader is
  removed and kept only as a frozen test oracle for a differential test.
- JSON contexts and Encodable models (WP3, decision D4): `LiquidObject(_:numbers:)` converts a
  Swift-JSON `JSONObject` and `LiquidObject(encoding:options:numbers:)` an `Encodable`
  model into a reusable render context for every existing `LiquidEngine` entry point;
  `LiquidValue(encoding:options:numbers:)` uses Swift-JSON's `JSONValueEncoder`.
  `LiquidSystemEnvironment(_:numbers:limits:)` admits JSON roots without wrappers, and
  `LiquidSystemEnvironment.Limits.site` admits a 1,000-entry content site, and
  `LiquidLimits.site` gives the matching render budget.
  `LiquidJSONNumberPolicy.shortestRoundTrip` rejects decimals that a `Double` cannot spell.
- JSON projections of CLI reports (WP4): `json` on `LiquidTemplateInspection`,
  `LiquidDependencyInspection` (with its node IDs and edges) and `LiquidRenderMetrics`
  reproduces the CLI's 3.0 documents; compact output is byte-identical. `JSON(_:)` keeps
  each integer's decimal spelling.
- **4.0:** the `liquid` CLI reads and writes JSON through Swift-JSON (WP5, decision D11).
  `--data` errors name the input (`<stdin>` for `-`) and give byte, line and column or
  a JSON Pointer, for example `ctx.json: JSON at byte 15 (line 2, column 14): Invalid
  JSON syntax`. Pretty documents (`inspect … --format json`, metrics files) now write
  `"key": value` and `{}`/`[]` and escape control characters as `\u00XX`; their keys,
  values and order are unchanged. Compact output (JSON diagnostics, text-mode lists)
  stays byte-identical. New `render --data-pointer POINTER` selects the context object
  inside `--data` by JSON Pointer (RFC 6901), for example `--data-pointer /site`.
- 4.0 public API baseline and documentation (WP6): the docs lane now pins
  `Documentation/PublicAPI-4.0.0.json` and checks a generated
  [API diff against 3.0.0](Documentation/Releases/4.0-API-Diff.md). Every removed or
  changed 3.0.0 declaration needs a reviewed entry; there are five, all `Int` to `Int64`
  (ADR 0003). The gate covers extensions of other modules' types such as
  `JSON.init(_:limits:)` and gives the same answer on Linux and macOS. New
  [4.0 migration guide](Documentation/Releases/4.0-Migration.md) and DocC article
  *JSON contexts*; README, package discovery, getting started and contributor rules
  describe the Swift-JSON dependency, the 4.0 platform minimums and WASI on `main`.
- 4.0 change register and evidence (WP7): [4.0-Change-Register.md](Documentation/Releases/4.0-Change-Register.md)
  lists every public change with its class, decision and tests. Eight new
  `JSONNumberBoundaryTests` cover the boundaries ADR 0001 requires, and
  [4.0-evidence](Documentation/Releases/4.0-evidence/README.md) retains the native and
  WASI lane results with SHA-256 checksums. No library change.
- 4.0.0 release qualification (WP8): Swift-JSON minimum `from: "1.13.0"` (resolved
  `7ee839c`) in the root, every example consumer and tool;
  [4.0.0 release notes](Documentation/Releases/4.0.0.md) with render, parse and `--data`
  measurements against 3.0.0. No library change.
- The `liquid` CLI builds for WebAssembly (`wasm32-unknown-wasip1`, Swift 6.4.2 WASM SDK)
  without patches (WP15): it imports `WASILibc` where neither Darwin nor Glibc exists, and
  writes `--output` and `--metrics` files in place under WASI, which has no temporary
  files for an atomic write. Other platforms keep atomic writes. WASI support is not
  claimed until the WP16 qualification lane passes.
- Add the `wasi` qualification lane and the required `Swift 6.4 / WASI` CI job (WP16): the
  pinned Swift WASM SDK, a byte-for-byte comparison of the WASI and native CLI under
  `wasmkit`, and the test suite under the pinned `wasmtime` 51.0.1. WASI-only test
  adaptations: fixtures load despite a Foundation resource-path defect, a 64 MiB wasm stack,
  and no `.timeLimit` (the WASI executor blocks while a `Task.sleep` is pending). One
  hard-link case is a listed WASI exclusion.
- **4.0 (breaking):** `LiquidExtensionProfile` is a struct with the static values `standard`
  and `closedSystemV1` instead of an enum (ADR 0002, maintainer decision 2026-12-16), so
  4.1 can add the Jekyll profile without breaking `switch` statements. Comparisons and
  `case .standard:` patterns keep working; an exhaustive `switch` needs a `default`.

## [3.0.1](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.1) — 2026-12-16

- Security: `escape`, `h` and `escape_once` escape on UTF-8 bytes like Shopify
  Liquid, so combining marks can no longer shield `&`, `<`, `>`, `"` or `'`
  ([GHSA-fg9p-7wh7-5h5r](https://github.com/ThorFuchs/Swift-Liquid/security/advisories/GHSA-fg9p-7wh7-5h5r)).
  `escape_once` keeps Shopify's entity set. Released from `release/3.0.x`.

## [3.0.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.0) — 2026-12-12

- Replace the production lexer/parser frontend with the single source-owned
  compilation path; retain historical comparison sources only in tests/tools.
- Preserve source ownership, bounded compilation work and cooperative
  cancellation; retain reviewed parsing-mode and diagnostic contracts.
- Correct literal bracket-key identity, exact range endpoints and mixed numeric
  ordering as described in the 3.0 change register.
- Add explicit host-object properties, dynamic families, typed indexing and
  bounded value capabilities; retain explicit host authorization.
- Add compile and report rendering conveniences, typed issues and resources,
  exclusive composition, recovery and optional measurements.
- Preserve literal raw-body whitespace and the protected comment ownership
  boundary; retain verified original-source syntax diagnostic positions.
- Deliver the CLI 3.0.0 identity, typed report and inspection migration guidance,
  and exact-source release evidence.
- Complete native and safety qualification on macOS ARM64 and Ubuntu x86_64/ARM64,
  the nine-lane release process and two controlled timing runs. Verify the
  published 3.0.0 tag, all four assets and an independent public-URL library/CLI
  installation. Review the [upgrade and qualification notes](Documentation/Releases/3.0.0.md)
  for measured tradeoffs and scope limits.

## 2.0.0 — 2026-11-14

- Follow Shopify partial-name evaluation and lazy selected-partial parsing for
  source dictionaries; provide an explicit host resolver and retain the
  byte-exact registry profile. Isolated render retains original host inputs.
- Add the opt-in closed system environment for bounded resident values,
  descriptors and representations, with explicit host-owned trust boundaries.
- Improve syntax and runtime diagnostics, nested comments, arithmetic, filters,
  and scope compatibility with the pinned Ruby reference.
- Record the independent Shopify suite's raw verdict alongside a reviewed
  five-conflict profile and a case-by-case audit of unexecuted variants.

- Add an immutable exact-name template registry, eight rendering overloads and two
  dependency-inspection overloads while preserving existing dictionary APIs.
  Qualify public registry consumers and cancellation-responsive test rendezvous.

- Normalize ASCII date strings with an invocation-owned byte scan and preserve the
  original regex for Unicode inputs. Retain public byte-boundary, policy and mixed
  concurrent-input regressions, all 222 controlled comparisons, the rejected
  matching-range candidate and unresolved historical performance flags.

- Retain controlled date-parser normalization, matching and capture observations,
  typed audit controls, immutable range snapshots and all comparison flags.
  Preserve production code, cancellation checkpoints and historical uncertainty.

- Isolate observed date-recognition, grammar, formatting and lowercasing CPU costs
  with controlled benchmarks and typed audit controls. Retain all comparisons,
  failures and historical flags; keep the production engine and cancellation
  checkpoints unchanged.

- Retain date CPU/executor traces, image-identity symbolication and complete
  benchmark reviews, with recorder failures and unresolved historical flags;
  preserve the production engine and all cancellation checkpoints.

- Qualify Git-free source exports against explicit inspected archive provenance,
  retaining the full native lane and exact source bindings without fabricating Git metadata.

- Retain direct 1.3.0-to-main date wall/CPU measurements and identical-source
  controls, including adverse filter observations and unresolved historical flags;
  keep the production engine and cancellation checks unchanged.

- Add date directive byte, budget, quota and cancellation regressions, and a
  compiled concurrent-batch consumer. Retain controlled caller/date findings
  and the rejected formatter hypothesis without changing engine execution.

- Present validated `when` unexpected-character errors with Ruby's bare reason,
  retaining original source coordinates and all existing parser behavior.

- Retain verified source context and positions for unexpected-character syntax
  errors, using an internal original-byte authority. Preserve the existing reason,
  parser acceptance and public APIs; ambiguous and unmapped contexts remain explicit.

- Support range `first`, `last` and `size` dot commands with pinned Ruby
  semantics, including descending endpoints and bracket-key separation.
  Keep finite admission and pinned fixtures unchanged.

- Reevaluate the case operand for every when comparison, following pinned Ruby
  through branch mutations, repeated alternatives and else-only cases. Charge
  performed work normally; preserve fixture bytes and existing expectations.

- Adopt Ruby's isolated-render host-input semantics: retain original admitted roots
  beneath local assignments and explicit partial bindings. Correct the single
  maintainer-reviewed authored assertion; keep pinned fixtures unchanged.

- Integrate the independent conformance work with quality sprint 4; preserve its
  cancellation, maintenance/release and hosted-workflow protections.
- Distinguish real null-valued case branches from else, and qualify typed size
  property lookup with exact-key precedence, bracket semantics and scalar counts.
- Record the historical R3 deferral of render-global visibility after an assertion
  conflict; retain the failed experiment and unchanged expectation from that
  checkpoint. The later, narrowly approved C adoption is recorded above.

- Reconcile LQ1 with quality sprint 3, preserve raw upstream comparison verdicts,
  add a supplemental diagnostic ledger and bind gates to their exact source revision.
- Correct strict2 bare-bracket rejection, for-modifier ordering and unnamed
  variable-cycle site identity with public, concurrency and parser-mode regressions.
- Document remaining acceptance/output differences and the design-only E3 RFC;
  independent conformance remains a failed, separately reported gate.

- Add an opt-in, isolated Shopify liquid-spec correctness lane with pinned sources,
  explicit transport/domain eligibility, raw protocol evidence and honest failures.
  This independent track does not revise any released fixture or receipt.
- Fix nonpositive `truncate` lengths to retain the ending, including overflow-safe
  `Int.min` handling; add public regressions in all three parser modes.
- Make the six public consumer packages independent of checkout directory name.
- Add a source-backed peer API crosswalk and five deferred design studies; keep
  the root dependency graph, default policies and released public API unchanged.
- Add a bounded synchronous execution path for small text/variable templates,
  retaining cancellation checkpoints, logical budgets and public APIs.
- Add public interpolation compatibility and differential budget regressions,
  including cancellation during stringification before output quota checks.

## 1.3.1 — 2026-10-15

- Add measured maintenance: immutable 1.3.0 comparisons, run-median spread and
  variance review flags, larger workload observations and coordinated cancellation
  response evidence. Require complete measurements and bound review during packaging.
- Cover explicitly released host callbacks across every rendering policy without
  timing-sensitive correctness assertions.
- Observe cancellation at output admission after synchronous filter work, preserving
  successful output, public APIs, byte quotas and logical counters.

- Verify GitHub-hosted contribution isolation and enforce runner provenance,
  read-only qualification, pinned actions and main-only Pages publishing with
  semantic policy regressions. Retain external-contributor approval controls.
- Add a clean public-URL installation gate for the immutable 1.3.0 library/CLI,
  package discovery guidance and explicit index-registration status. Preserve
  the core dependency graph, runtime, public APIs and fixture pins.

- Add fixed-seed adversarial Unicode, JSON, parser and byte-capacity boundaries;
  replace scheduling-dependent cancellation tests with coordinated entry/callback
  tests and independent reuse checks.
- Fix recursive JSON-reader stack exhaustion exposed by the 128-level nesting
  regression under AddressSanitizer; retain the public nesting boundary and ordered
  scalar-exact values with iterative container parsing.
- Require structured Swift Testing evidence with exact reviewed function/case
  inventories, explicit skip/issue/cancellation accounting and real runner rejection
  probes. Repeat the selected boundary tests under parallel execution.

- Refresh the README, contributor guidance and hosted documentation entry point,
  linking directly to Shopify Liquid and the independent Golden Liquid corpus.
- Qualify every authored public API comment and preserve the 1.3.0 declaration
  baseline; compile and check the README's six runnable Swift examples.
- Add deterministic public rendering properties, an independent dependency-cycle
  oracle and cancellable callback-test barriers. Retain runtime behavior, fixture
  pins, one library/CLI and the empty root dependency graph.

## 1.3.0 — 2026-10-15

- Avoid repeated failed bridge casts for native strings at custom-filter boundaries,
  preserving typed values, exact text and cumulative admission budgets.

- Adopt the [1.3 roadmap](Documentation/Records/Roadmaps/Roadmap-1.3.md) and add bounded source/parsed
  partial-dependency inspection, retaining exact names, missing/dynamic references
  and deterministic strongly connected cycle groups without evaluation or I/O.
- Add explicit `liquid analyze --dependencies` with a separate versioned report,
  bounded directory admission and public consumer. Preserve 1.0–1.2 behavior.
- Qualify the dependency-report JSON Schema with published Swift-JSON 1.3.0 in a
  standalone tool; retain the empty root dependency graph.
- Prepare matched qualification against immutable 1.2.0 with all 26 common
  records, retained samples, the separate metrics phase and graph workloads.
  Add release-evidence admission regressions and polished 1.3.0 notes.

## 1.2.0 — 2026-10-15

- Add opt-in source/parsed render metrics with monotonic durations and existing
  invocation budget consumption, including explicit diagnostic rendering.
- Add `liquid render --metrics PATH` with separate schema-versioned JSON, protected
  input/output destinations and atomic metrics writing after output delivery.
- Preserve 1.0/1.1 APIs, default rendering, fixture pins and the dependency-free
  core; add public metrics regressions, a fourth consumer and measured workloads.
- Qualify 54 test functions, four public consumers, 60 CLI cases, AddressSanitizer,
  four ThreadSanitizer concurrency cases and four simulator-SDK library builds.
- Compare all 14 common workload/mode records with immutable 1.1.0 using its
  unchanged harness; measure 24 candidate metrics-enabled/disabled pairs across
  both error policies in separate ABBA blocks with retained samples, checksums
  and review flags.
- Include source, DocC and qualification archives with checksums and
  [release notes](Documentation/Releases/1.2.0.md).

## 1.1.0 — 2026-10-14

- Add typed, immutable engine-scoped `LiquidFilter` callbacks with positional and
  ordered named values, protected standard names, cumulative value admission and
  explicit recoverable `LiquidFilterFailure` errors.
- Add source/reused-template AST inspection and `liquid analyze` with deterministic
  text and schema-versioned JSON, without evaluation, callbacks or partial loading.
- Preserve the 1.0 public initializer/render APIs, default Shopify core behavior,
  fixture bytes, parser modes, licenses and checksums; keep the core dependency-free.
- Add public filter/inspection consumers, application reuse guidance, regression
  and concurrency coverage, 15 separate paired host reference cases and 33 CLI checks.
- Add filter/inspection release workloads and a pinned common-harness comparison
  against 1.0.0, with repeated ABBA runs, per-run latency summaries and review flags.
- Include [release notes](Documentation/Releases/1.1.0.md), compiled documentation,
  reproducible source archives, qualification evidence and checksums through final gates.

## 1.0.0 — 2026-10-14

The first stable release of Swift-Liquid: Shopify Liquid templates in modern
Swift, with a focused public API, a command-line tool, and no SwiftPM dependencies.
Requires Swift tools/compiler 6.4 or later in Swift language mode 6.

### Library and CLI

- One `Liquid` library and one `liquid` executable, extracted from RhoeLiquid
  with retained source attribution and Apache-2.0 licensing. Ruby Date adaptations
  retain their BSD terms; fixture licenses are included.
- Checked Sendable values and engines, immutable reusable templates, ordered
  objects, and invocation-owned rendering state for concurrent use.
- Standard open-source Shopify Liquid tags and filters, lax/strict/strict2 parser
  modes, explicit partials, ordered JSON input, and configurable resource limits.
- Raising rendering and explicit `renderWithDiagnostics` recovery, with error
  order, line numbers, and partial names. Cancellation and operational failures
  remain errors in both APIs.
- Ruby Date/Time recognition and missing-component defaults, deterministic
  reference clocks, fixed offsets, exact parsed decimal fractions, and Liquid
  date formatting.
- CLI rendering and validation, stdin and JSON context support, explicit partial
  directories, diagnostics on stderr, and atomic output-file replacement.
- Compiled DocC API reference and guides, public consumer examples, and documented
  language, error, date, concurrency, and performance contracts.

### Qualification

- All 1,098 pinned Golden Liquid cases preserved without exclusions, plus 221
  authored compatibility probes, 337 Ruby date source-table cases, and 376 public
  date-filter cases.
- The pinned Ruby reference evaluates 2,032 checks: 1,502 successful renders,
  337 parsed grammar cases, 132 expected language errors, 26 recovered errors,
  and 35 explicit supported-year boundary checks. No failures, skips, or reference
  errors are accepted; recovered errors and boundaries are counted separately.
- Debug and release tests, an independent public consumer, CLI behavior checks,
  AddressSanitizer, ThreadSanitizer, and simulator-SDK library compilation.
- Five native release benchmark workloads with output checksums and environment
  receipts. Measurements establish a baseline; no comparative speedup is claimed.
- Reproducible tracked-source archives, a clean extraction rebuilt and tested,
  compiled documentation archives, and SHA-256 checksums.

### Compatibility contract

The target is Shopify's open-source Liquid core, pinned to Liquid 5.14.0, Ruby
4.0.1, Date 3.5.1, and Time 0.4.2. Shopify storefront objects and theme-only tags,
custom tag/filter APIs, Rhoe services, macros, inheritance, and document rendering
are outside this release.

The hosting timezone is UTC; supported calendar years are 1–9999. Values use
bounded `Int` and finite `Double`, with configurable resource budgets and native
Unicode case mapping. These are explicit compatibility boundaries, not proof of
equivalence for every possible Liquid program.

Runtime qualification covers macOS with Swift 6.4. Library compilation covers
the iOS, tvOS, watchOS, and visionOS simulator SDKs at the declared deployment
minimums; device execution and Linux are not qualified by those checks.
