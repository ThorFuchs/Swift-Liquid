# Explicit report rendering

`LiquidEngine.compile` delegates to `LiquidTemplate` with the engine's limits. A parsed template can be reused across render invocations and tasks. Each report call owns its renderer, counters, diagnostic collection and optional measurement. The report route checks the current engine's source and nesting limits for parsed roots and parsed partials.

```swift
let engine = LiquidEngine()
let template = try engine.compile("Hello, {{ name }}!")
let report = try await engine.renderReport(
    template, context: ["name": "Ada"],
    options: .init(policy: .recover, collectMetrics: true)
)
// report.output == "Hello, Ada!"
// report.hasErrors == false
```

A composition is exactly one of no partials, parsed dictionary, lazy sources, or exact registry. Lazy sources are admitted with the root and parsed on selection; an invalid unused source is not parsed. They inherit the root's syntax mode. Exact registries prepare all entries before rendering, including unused entries, and have a separate syntax mode for raw entries. Parsed inputs may use application extension profiles (custom filters and tags); parsed partials must share the root's profile when either carries filters, as in plain rendering. The closed system profile is rejected here; closed system templates have their own report route (see below). Exact registries reject nonempty host roots before callbacks; other routes permit registered host roots.

The report method throws `LiquidError` for known engine failures. `CancellationError` and unexpected callback errors, including callback-thrown `LiquidError` values, propagate unchanged. `LiquidCallbackFailure`, thrown by a filter, tag or host callback, is explicitly recoverable under `.recover` and produce `LiquidIssue` diagnostics; an error-free output has an empty diagnostics array. Error text is included or suppressed according to existing Liquid recovery behavior. Compatibility methods retain their existing errors and results.

A `LiquidIssue` contains a stable code, phase, message and optional verified source/resource. For this increment, source byte extents are unavailable; an original line and partial name are included only when the existing renderer establishes them. A `nestingDepth` limit error does not identify which depth was exhausted and therefore has no resource identity. Messages may include callback-provided data.

When `collectMetrics` is false, no timing snapshot is collected. For parsed and lazy-source compositions, total duration begins before source admission and parsed-root validation; lazy partial parsing is included in total duration and `parseDuration` is nil. For exact registries, total duration begins before report-specific partial-profile screening and exact preparation; `parseDuration` sums actual raw-entry parsing and is nil when all entries are parsed. Existing counters and timing infrastructure are shared. Source bytes include all supplied partials, including unused ones. Metrics are returned only after successful output admission; errors and cancellation return no report. Logical work counters are not memory, CPU or wall-time guarantees.

When the engine parses a selected lazy partial or raw exact-registry entry and
finds invalid syntax, the report identifies the actual stored partial name with
an unavailable byte extent. Recovered partial diagnostics also retain the stored
name's exact UTF-8 bytes. The source-owned compiler retains the original
source internally, but the report does not automatically expose every
compiler coordinate or byte range. When a verified public extent or
coordinate is unavailable, the report leaves it unavailable. A selected
partial's compilation work-limit failure is also projected with its actual
stored identity, compilation phase and resource `.other("parseWork")`.
Compatibility routes retain their established error types.

## Output origins

Swift-Liquid 4.1 API. `LiquidReportOptions(recordOrigins:)` asks the report to
record, for every byte range of the output, the template bytes and input values it
came from:

```swift
let report = try await engine.renderReport(
    template, context: context,
    options: .init(recordOrigins: LiquidOriginRecording())
)
for segment in report.origins!.segments {
    // segment.output: UTF-8 range in report.output
    // segment.source: template and UTF-8 range (nil when unknown)
    // segment.includeStack: partial call sites, root first
    // segment.inputs: .none, .value(collections.posts[1].title), .derived, .unknown or .unrecorded
}
```

Recording is opt-in. Without it, `origins` is nil, and the engine takes the same
paths as before, with the same output and cost. With it, rendering runs on the
general path, and the output stays byte-identical; the test suite checks this for
every golden and compatibility fixture.

Segments are sorted, gapless and cover the output exactly. Input paths are
resolved: `for`, `tablerow` and `cycle` name the element index in the original
collection, through `offset`, `limit`, `reversed`, filters in the loop tag, `assign`, `capture`, `include`, `render`
and the structural filters `sort`, `sort_natural`, `reverse`, `where`, `reject`,
`find`, `first`, `last`, `uniq`, `compact`, `concat`, `slice` and `map`. When
identical elements cannot be told apart, every candidate is named, and later
steps such as `.title` continue on each. Markup the engine writes, such as
`tablerow` rows and cells, reports its tag and no input. A filter that
changes its value reports `.derived` with all its inputs in first-use order; it
makes no claim about which characters came from which input. Template text reports
its source range and no input; text trimmed by `{%-` or `-%}` reports the bytes that
remain.

Custom filters report `.unknown` unless they declare their origin, either with
`LiquidFilter(_:origin:body:)` (`.passthrough` or `.derivedFromArguments`) or with
`LiquidFilter.resolving(_:body:)`, whose body returns a `LiquidFilterResult` with a
`LiquidValueOrigin`. A lookup filter that returns another collection's entry
declares `.path(collections.authors[0])`, and reads from the result continue that
path.

Recording is bounded by `maxSegments` and `maxInputsPerSegment`. Past the segment
limit, the rest of the output is one `.unrecorded` segment and `isTruncated` is
true; a cut input list is marked incomplete. Origins are tracked while rendering;
the output is never compared with input text afterwards. Where the engine cannot
establish an origin, for example after a recovered error that rolls back partial
output, it reports `.unknown` or a nil source.

## Output sinks

Swift-Liquid 4.1 API. `renderReport(_:context:options:into:)` writes the output to
a `LiquidOutputSink` instead of returning it. The sink receives consecutive pieces
of valid UTF-8 that together are exactly the bytes the same render returns. The
report's `output` is then empty and `outputByteCount` counts the bytes written;
diagnostics, metrics, origins and read sets work as usual. `LiquidStringSink`
collects the output in memory.

```swift
let sink = LiquidStringSink()
let report = try await engine.renderReport(template, context: context, into: sink)
let html = await sink.output
```

**When a render fails after writing.** The sink may already hold the start of the
output; the engine does not take bytes back. A `LiquidError` reports in
`bytesWritten` how many bytes reached the sink. Cancellation and errors thrown by
application callbacks or by the sink itself propagate unchanged. A host that
forwards bytes directly to a client must be able to abandon a response that has
already started, for example by closing the connection, or should buffer until the
render returns. With `.recover`, recoverable errors write their error text and
rendering continues, as without a sink.

In 4.1 the engine writes once per top-level node of the root template and the rest
when rendering ends. Finer streaming from inside loops and partials can follow
without changing this contract. Rendering into a sink uses the general render path.

## Read sets

Swift-Liquid 4.1 API. `LiquidReportOptions(recordReads: LiquidReadRecording())`
returns a `LiquidReadSet` in `report.reads`: what the render looked at, for
incremental builds that re-render only pages whose inputs changed.

| Field | Meaning | Re-render when |
| --- | --- | --- |
| `values` | Paths whose whole value was used: output, conditions, filter inputs | a value at or under the path changes |
| `enumerations` | Collections whose length, order or keys were used (`for`, `tablerow`, `size`) | members are added, removed or reordered |
| `missing` | Paths looked up that did not exist | the path appears |
| `partials` | Stored names of loaded partials | a partial changes |
| `layouts` | Layouts used by profiles that have them; empty otherwise | a layout changes |
| `readsReferenceTime` | `"now"` or `"today"` was passed to `date`, or a filter read `LiquidFilterContext.referenceTime` | always, or on a schedule |
| `opaque` | Custom filters that declare no origin, and host objects | the host decides |
| `isTruncated` | `maxPaths` was reached | always |

Paths are resolved like output origins: `post.title` inside a loop is
`collections.posts[1].title`. A value that is only handed on (assigned, passed to a
partial or iterated) is not read itself; what the receiver reads from it is
recorded. Filters that look at every element (`sort`, `where`, `map`) record the
whole collection as a value. Only branches that run and partials that load add
reads. Custom filters that declare an origin with `LiquidFilter(_:origin:body:)` or
`LiquidFilter.resolving(_:body:)` are not opaque; a declared `.path` origin is
recorded where its result is read. What a contextual filter reads through its
`LiquidFilterContext` (`value(at:)`, `evaluate(_:binding:)`) is recorded like a
template read; names it binds for one evaluation are not inputs. Arguments of
application tags count as values. Recording is bounded and runs on the general
render path; output is unchanged.

## Closed system templates

Swift-Liquid 4.3 API. Templates with the closed system profile render with a
resident `LiquidSystemEnvironment` and an exact `LiquidTemplateRegistry`, not with a
`LiquidObject` context. `renderReport(_:environment:registry:options:)` and its
`into:` sink variant give them the same report as the other routes:

```swift
let root = try LiquidTemplate(source, syntaxMode: .strict2, extensionProfile: .closedSystemV1)
let report = try await engine.renderReport(
    root, environment: environment, registry: registry,
    options: .init(recordReads: LiquidReadRecording())
)
// report.reads!.values: paths from the environment's root names
```

The output is the output of `render(_:environment:registry:)`. The registry is the
composition, so `options.composition` must be `.none`, and host objects are refused;
both fail with `.invalidConfiguration` before rendering. Policy, metrics, origins,
read sets, parts and sinks work as described above. Admission is the same as for
`render(_:environment:registry:)`: the root and parsed entries must share the
profiles, and every entry is prepared before rendering. Profile and availability
failures (`LiquidError.incompatibleProfile` and
`LiquidError.systemUnavailable(property:state:)`) propagate unchanged under both policies. Reading a
system property such as `.$descriptor` reports its base path with an unknown origin;
the property itself is not a field path.
