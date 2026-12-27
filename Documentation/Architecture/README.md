# Architecture

The public package contains one `Liquid` library and one `liquid` executable.
There are no package dependencies in 3.x. [ADR 0001](Decisions/ADR-0001-Swift-JSON-Core-Dependency.md)
adopts Swift-JSON as the core JSON foundation: from 4.0 its `JSON` product is the only
dependency. [ADR 0002](Decisions/ADR-0002-Jekyll-Compatibility-Profile.md) adds the
`LiquidJekyll` library product with Swift-GFM and Swift-Highlight in 4.1 (decision D10). The
[4.0 work packages](Decisions/Swift-Liquid-4.0-Work-Packages.md) plan both, together with
WebAssembly qualification under [ADR 0003](Decisions/ADR-0003-Platform-Independent-Integer-Domain.md)
(a 64-bit integer domain on every platform).
[ADR 0004](Decisions/ADR-0004-Public-Extension-API.md) defines the public extension API of 4.1:
composable extension profiles, filter context, typed filter arguments and custom tags.
[ADR 0005](Decisions/ADR-0005-Layouts-And-Slots-Profile.md) adds the opt-in `layouts` profile
(layout inheritance and slots).
[ADR 0006](Decisions/ADR-0006-Structured-Rendering-Parts.md) adds the opt-in `parts` profile
(structured rendering). The adaptation starts from
RhoeLiquid commit `9e52492671bc31741932811fe689a86fed76be69`; the extraction
manifest records source paths and original file hashes.

The public boundary is explicit: typed values and contexts, reusable templates,
engines, filters, registered host capabilities, partial composition, inspection,
finite limits and typed report/diagnostic results. Values, engines and templates
use checked Sendable conformance. The 3.0 production frontend compiles original
UTF-8 through a single source-owned path to a validated internal AST; the historical
lexer and parser are retained only as test/tool comparators, never a runtime fallback.
The AST, evaluator and supporting types remain internal implementation details.
See the [3.0 notes](../Releases/3.0.0.md) and [report API](../ReportRendering.md).

Each render creates its own renderer and budget. No actor serializes unrelated
render operations; no mutable cache or registry is shared between callers.
The private evaluator currently bridges admitted values to `Any` within one
invocation. This is an implementation boundary, not a public Sendable escape.
Foundation is used for text utilities, dates, and JSON string decoding. It does
not execute template code or provide implicit template loading.

Parsed partials are immutable and supplied in a source map. The renderer resolves
exact names and an optional `.liquid` suffix. `render` isolates local scope and
`include` shares Liquid state. All nested operations share one rendering budget.

Native String storage replaces upstream's unsafe inline byte representation.
Global registries, memory-pressure observers, optimized shared renderer caches,
data adapters, services, and document products are excluded from the public package.
The standard AST excludes macro, contract, inheritance, pipeline, and custom-tag
nodes. Variable and property keys preserve decoded Unicode scalar spelling.
String operations use Liquid code-point semantics rather than Swift grapheme counts.

Limits admit source and context before parsing/evaluation, check active nesting,
charge evaluation and loop work, and reject oversized rendered outputs. They are
logical operation capacities. Synchronous standard-library/Foundation helpers and
temporary intermediate allocation are not a hard heap/RSS or instruction quota.
Cancellation is checked at operation entry and execution boundaries.

Date recognition ports the pinned Ruby Date/Time grammar into Swift. Compiled
regular expressions are immutable and shared; parsing fragments, the base clock,
and recovered diagnostics belong to each invocation. An explicit reference time
makes partial-date parsing repeatable. BSD notices accompany the adaptations.

The 1.1 inspection API traverses the same internal AST used for
rendering. It retains the parsed partial reference alongside the existing render
name, distinguishes literal/dynamic includes, and returns an immutable summary.
Each traversal owns exact UTF-8 sets and checks source/depth limits and
cancellation. It does not enter the evaluator or call filters/load partials. The
CLI formats this summary without maintaining a separate source scanner. See
[inspection](../Inspection.md) for the API and versioned JSON contract.

Opt-in metrics share the normal execution path and snapshot its invocation budget
after final output admission. Immutable results include monotonic durations and
counts; measurement creates no shared mutable state, evaluator work or library
I/O. Ordinary APIs do not read a measurement clock. See [metrics](../Metrics.md).
