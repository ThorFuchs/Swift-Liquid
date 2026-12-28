# Runtime errors and explicit recovery

`render` throws when a runtime operation fails, following Shopify's raising
render API. Parsing, cancellation, unsupported values, and exhausted budgets
also throw. The CLI uses this behavior and preserves an existing output file
when rendering fails.

Ruby's non-raising renderer can recover an error and continue. Output alone is
insufficient to distinguish that behavior from an error-free render. Use
`renderReport` with the `.recover` policy when recovery is part of your
application:

```swift
let engine = LiquidEngine()
let template = try engine.compile("A{% assign b = items | reject: missing %}B")
let report = try await engine.renderReport(
    template, context: ["items": ["x"]], options: .init(policy: .recover)
)
// report.output == "AB"
// report.diagnostics[0].message == "cannot select the property ''"
// report.diagnostics[0].source?.line == 1
```

Diagnostics retain encounter order, line numbers where available, and partial
names. Each invocation owns its diagnostic array. Reusing an engine or parsed
template does not carry errors into later renders.

For a raising render that also needs source information, use `renderReport`
with its default `.fail` policy. It stops at the first recoverable Liquid runtime
failure and throws `LiquidError`, whose issue carries the line and
partial name only when available. This does not recover output; ordinary
`render` retains its existing error type and behavior. Cancellation,
quota, security and unexpected host failures remain terminal.
Rewritten `{% liquid %}` bodies do not yet have a verified original source map,
so their raising diagnostics omit the line rather than reporting a derived one.

Unexpected-character syntax errors can retain a verified original source excerpt
and construct/header position. These positions use one-based LF lines and Unicode
scalar columns; Ruby column parity is not claimed. Ambiguous, rewritten and inner
`liquid` contexts keep their existing failure when an original context cannot be
established. Syntax errors still throw through every rendering policy. See the
[internal source-origin contract](Records/Conformance/LQ1-R5/INTERNAL_SOURCE_ORIGIN.md) for coverage and
the distinction between source, construct and offending-character positions.
`when` lexical errors present the bare reason, matching pinned Ruby's direct
branch parser, while retaining their verified origin and position. Other
constructs keep their existing context wrappers.

In every syntax mode an error inside `assign` is recorded while its rendered
text is suppressed. Output variables and `echo`
emit error text; captures and explicit partials retain the same boundaries.
For `if`, `unless` and `for`, recovered errors carry the block's source line.
Statically blank blocks suppress the error text while retaining the diagnostic, in
every syntax mode. Strict2 emitted it until Swift-Liquid 4.0.2, matching Ruby
Liquid 5.14.0; Ruby Liquid 5.14.1 and Swift-Liquid 4.0.3 suppress it there too.
Unknown filters with strict filtering record an error without emitting error
text. Failed assignments leave the previous variable value intact.

Recovery applies to Liquid runtime errors. It never converts cancellation,
syntax failures, unsupported numeric/date values, security failures, or resource
exhaustion into successful output. An application must inspect diagnostics
before treating a recovered result as error-free.

Application filters opt into this recovery only by throwing `LiquidFilterFailure`.
Unexpected host errors propagate unchanged, and cancellation is checked again
after awaiting a callback. See [custom filters](CustomFilters.md) for value
admission, shared budgets and the 1.1 extension contract.

Report metrics follow the same policies. Failed invocations return no metrics.
See [metrics](Metrics.md). The 4.x methods `renderWithDiagnostics`,
`renderWithMetrics`, `renderWithDiagnosticsAndMetrics` and
`renderLocatingFailures` were removed in 5.0.

The independent corpus's unchanged `reject: missing` case is qualified against
both its empty output and its recorded error. Its sidecar annotation is pinned
separately and checked by both runtimes. Reference receipts count recovered
errors separately from successful renders; no fixture is excluded or rewritten
to disguise the error.

## One error type (5.0)

Since 5.0 `LiquidError` is a struct with the fields of `LiquidIssue`: `code`,
`phase`, `message`, `source`, `resource`, `jsonPointer` and `bytesWritten`, plus
the parser's `line` and `column`. `issue` returns the same failure as a
`LiquidIssue`. The 4.x cases remain as constructors (`LiquidError.syntax(message:line:column:)`,
`.rendering(_:)`, `.limitExceeded(_:)`, `.invalidValue(_:)`), so throwing code and
equality checks keep compiling. A `catch` that matched a case reads the code instead:

```swift
do {
    _ = try await engine.render(template, context: context)
} catch let error as LiquidError where error.code == .syntax {
    print(error.message, error.line ?? 0, error.column ?? 0)
}
```

`line` and `column` come from the parser and do not say which template they
belong to. `source` is set only when that template is verified.

The report API, JSON input, system values, `LiquidTemplateCache` and
`LiquidDirectorySource` throw the same type:

| Failure | `code` | Constructor or field |
| --- | --- | --- |
| report failure (was `LiquidOperationFailure`) | any | `issue`, `bytesWritten` |
| JSON input (was `LiquidJSONError`) | `invalidJSON` | `jsonPointer`, `jsonByteOffset`, `line`, `column` |
| unavailable system property | `systemUnavailable` | `systemUnavailable(property:state:)`, `systemProperty` |
| incompatible system profile | `invalidConfiguration` | `incompatibleProfile` |
| template cache | `invalidConfiguration`, `limitExceeded` | `templateNotFound(_:)`, `templateCacheFull(_:)` |
| directory source | `invalidConfiguration`, `limitExceeded`, `invalidValue` | `unreadableTemplateDirectory(_:)`, `templateFileTooLarge(_:)`, `templateFileNotUTF8(_:)`, `tooManyTemplates(_:)` |

Only Swift-Liquid creates an error with a source, resource, JSON Pointer or
byte count: the memberwise initializer is not public, so a callback cannot claim
a location it did not establish.

## Reading any Liquid error as an issue

`error.liquidIssue` reads every Liquid error type as one `LiquidIssue`: report
failures and every other `LiquidError` (since 5.0 also JSON input, system-value,
template source and cache failures), `LiquidRenderFailure`, registry admission errors,
and the recoverable `LiquidFilterFailure` and `LiquidHostFailure`. It is `nil` for
cancellation and for errors Liquid does not define.

```swift
do {
    _ = try await engine.renderReport(template, context: context)
} catch let error where error.liquidIssue?.code == .limitExceeded {
    // error.liquidIssue?.resource names the exhausted budget when it is known.
}
```

A source location, JSON Pointer (`jsonPointer`) or sink byte count
(`bytesWritten`) is set only when the error established it. Code that reads
errors this way keeps working when Swift-Liquid 5.0 joins these types into one
error type; see [Migrating to 5.0](Migrating-to-5.0.md).
