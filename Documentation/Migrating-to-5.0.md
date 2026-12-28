# Migrating to 5.0 (draft)

Swift-Liquid 5.0 removes deprecated API and opens types that grew in 4.x. Most
changes can be made while still on 4.3: code that follows this guide builds with
4.3 and 5.0. This guide is a draft and changes until 5.0.0 is released.

| 4.x | 5.0 | Possible on 4.3 |
| --- | --- | --- |
| `renderWithDiagnostics`, `renderWithMetrics`, `renderLocatingFailures`, `renderWithDiagnosticsAndMetrics` and the deprecated `render` overloads | `renderReport(_:context:options:)`; each deprecation message names the options | yes |
| `LiquidJSON(json:)` | `LiquidJSON(parsing:)` | yes |
| `LiquidRenderResult`, `LiquidMeasuredRenderResult`, `LiquidDiagnostic` | `LiquidRenderReport`, with `diagnostics: [LiquidIssue]` and `metrics` | yes |
| An exhaustive `switch` over a Liquid enum | add `@unknown default:`; 4.3 warns at each such switch | yes |
| `catch LiquidError.syntax(let message, let line, let column)` and the other error types | `catch let error as LiquidError where error.code == .syntax` and read `error.message`, `error.line`, `error.column`; or read `error.liquidIssue` (code, phase, message, source, resource), which works on 4.3 too | `liquidIssue` yes |
| `catch let failure as LiquidOperationFailure` | `catch let error as LiquidError`; the old name stays as a deprecated alias | `liquidIssue` yes |
| `LiquidJSONError` (`pointer`, `byteOffset`) | `LiquidError` with code `invalidJSON` (`jsonPointer`, `jsonByteOffset`) | `liquidIssue` yes |
| `LiquidSystemError`, `LiquidTemplateCacheError`, `LiquidTemplateSourceError` | `LiquidError` and its constructors, such as `.systemUnavailable(property:state:)` or `.templateNotFound(_:)` | `liquidIssue` yes |
| `throw LiquidFilterFailure(...)`, `throw LiquidHostFailure(...)` | `throw LiquidCallbackFailure(...)`; the old names stay as deprecated aliases, and either one now recovers in filters, tags and hosts | not needed |
| A callback stored with an explicit closure type whose parameter is not `Sendable`, such as `@Sendable (LiquidTagCall) async throws -> String` | drop the type annotation | yes |
| A filter or tag that passes `LiquidFilterContext` or `LiquidTagCall` to its own `async` function | mark that function `nonisolated(nonsending)`, or enable `NonisolatedNonsendingByDefault` | yes |
| `inspection.layoutCalls` (`LiquidLayoutCall`) | `inspection.partialCalls` with kind `.layout` or `.embed` and `filledSlots`; the old property stays as a deprecated view | no |
| Swift-JSON 1.x in the same package graph | Swift-JSON 2 | yes |

Packages that declare `.package(url: ..., from: "4.x")` never resolve 5.0 by
themselves; they need a release that admits `"5.0.0"`.

The breaking changes are tracked in the
[5.0 milestone](https://github.com/ThorFuchs/Swift-Liquid/milestone/5).
