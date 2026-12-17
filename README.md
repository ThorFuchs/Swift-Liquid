# Swift-Liquid

**Shopify Liquid templates for modern Swift. One library, one CLI, built on Swift-JSON.**

Render HTML, email, Markdown and configuration files with typed values, reusable
parsed templates and Swift 6 concurrency. Supply partials and application filters
explicitly, inspect templates before rendering, and opt into typed render reports,
timing and budget metrics when you need them. Each operation owns its mutable
state. Explicit host capabilities expose only what the application registers.

[![CI](https://github.com/ThorFuchs/Swift-Liquid/actions/workflows/ci.yml/badge.svg)](https://github.com/ThorFuchs/Swift-Liquid/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/ThorFuchs/Swift-Liquid)](https://github.com/ThorFuchs/Swift-Liquid/releases/latest)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[Read the documentation →](https://thorfuchs.github.io/Swift-Liquid/)

**Current stable release: [3.0.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.0)** (12 December 2026).
Published and verified through a fresh public-URL SwiftPM consumer and CLI build.
Maintained by [Thorsten Fuchs](https://github.com/ThorFuchs).
The [3.0 upgrade guide](Documentation/Releases/3.0.0.md) describes source-owned
compilation, the new typed report API and migration from 2.0.0. See the
[2.0.0 notes](Documentation/Releases/2.0.0.md) for the previous release.
The documentation site tracks admitted `main` builds. Release assets include
source, compiled DocC, qualification evidence and SHA-256 checksums bound to
the exact version; documentation on a later branch is not part of an older tag.

**Coming in 4.0 (on `main`, not released):** JSON contexts through
[Swift-JSON](https://github.com/ThorFuchs/Swift-JSON), `Int64` integers on every
platform, WebAssembly (WASI) support and raised Apple minimums. The
[4.0 migration guide](Documentation/Releases/4.0-Migration.md) lists every change;
the installation snippet below stays on 3.0.0 until 4.0.0 is published.

**Start here:** [Installation](#installation) · [First render](#render-a-template) ·
[Render reports](#request-a-render-report) · [CLI](#use-the-cli) ·
[Compared with Ruby](#compared-with-ruby-liquid) · [Developer guides](Documentation/README.md) · [Upgrade to 3.0](Documentation/Releases/3.0.0.md)

## Why Swift-Liquid?

- **A focused language target.** Shopify's open-source Liquid core, with standard
  tags, filters, parser modes and explicit error recovery.
- **Parse once, share safely.** Engines, templates, inputs and results have checked
  `Sendable` conformance. Variables, counters, diagnostics and budgets belong to
  one invocation.
- **Explicit composition.** Pass partials by name and configure typed custom
  filters on an immutable engine. The library performs no implicit file or network I/O.
- **Useful inspection.** Analyze the actual AST, then inspect an explicit partial
  bundle for literal dependencies, missing references, dynamic includes and cycles.
- **Finite, observable work.** Cumulative quotas and cooperative cancellation are
  part of the operation contract. Metrics are opt-in.
- **Evidence you can inspect.** Pinned independent fixtures, comparisons with Ruby
  Liquid, public consumers, Swift Testing, sanitizers and retained release measurements.

## Requirements and products

| Requirement | Baseline |
| --- | --- |
| Swift tools and compiler | 6.4 or later |
| Swift language mode | 6 |
| Declared Apple minimums | 3.0.0: macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1. `main` (4.0): macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2 |
| 3.0 correctness qualification | macOS ARM64, Ubuntu 24.04.5 LTS on x86_64 and ARM64, using Swift 6.4.2; four Apple simulator SDK compilation gates |
| Package products | `Liquid` library and `liquid` executable |
| Root package dependencies | 3.0.0: none. `main` (4.0): [Swift-JSON](https://github.com/ThorFuchs/Swift-JSON)'s `JSON` product only. Foundation comes from the platform SDK |
| WebAssembly | `main` (4.0): `wasm32-unknown-wasip1` with the Swift 6.4.2 WASM SDK; library tests and the `liquid` CLI run under wasmtime in the required `Swift 6.4 / WASI` CI job. 3.0.0 makes no WASI claim |
| License | Apache-2.0 original code, with retained upstream notices |

The platform evidence is bound to the exact published 3.0.0 source in
[PR #46](https://github.com/ThorFuchs/Swift-Liquid/pull/46). Simulator compilation
does not establish device execution or runtime coverage on older Apple OS versions.
Browser execution is not qualified. Applications linking `Liquid` 3.0.0 acquire no
package dependencies; from 4.0 they acquire Swift-JSON and nothing else.

## Installation

Add the published package to your SwiftPM manifest's dependencies:

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Liquid.git", from: "3.0.0")
```

Then add the library product to your target:

```swift
.product(name: "Liquid", package: "swift-liquid")
```

In Xcode, use **File > Add Package Dependencies**, enter the repository URL
above, select the 3.0 release line and add the `Liquid` library product to your
target. Use an exact version requirement when you need reproducible resolution.
For a source-built CLI, public-URL installation verification and index status,
see [package discovery](Documentation/PackageDiscovery.md).

See the complete [public consumer package](Examples/Consumer). The executable
examples below are also [compiled and run in CI](Examples/READMEConsumer).

## Render a template

```swift
import Liquid

let engine = LiquidEngine()
let output = try await engine.render(
    template: "Hello, {{ name | upcase }}!",
    context: ["name": "Swift"]
)
print(output) // Hello, SWIFT!
```

Context values use Swift literals: strings, integers, finite floating-point
numbers, booleans, arrays, objects and `nil`. Only `nil` and `false` are falsy;
zero, empty strings and empty arrays are truthy. Object literals retain insertion
order and the exact Unicode scalar spelling of keys.

## Parse once, render many times

```swift
import Foundation
import Liquid

let engine = LiquidEngine()
let template = try LiquidTemplate("{% for item in items %}{{ item }} {% endfor %}")
let output = try await engine.render(template, context: ["items": ["one", "two"]])
print(output.trimmingCharacters(in: .whitespaces)) // one two
```

Keep parsed templates in your application and share them across tasks. Each render
gets independent state. There is no implicit global cache or mutable registry.
See [limits and concurrency](https://thorfuchs.github.io/Swift-Liquid/documentation/documentation/limitsandconcurrency/).

## Request a render report

```swift
import Liquid

let engine = LiquidEngine()
let template = try engine.compile("Hello, {{ name }}!")
let report = try await engine.renderReport(
    template, context: ["name": "Ada"],
    options: .init(policy: .recover, collectMetrics: true)
)
print(report.output) // Hello, Ada!
```

A report returns recovered diagnostics and optional metrics with completed output.
Check `report.hasErrors` or `report.diagnostics` before using recovered output.
The default policy is `.fail`; known terminal engine failures in this API use
`LiquidOperationFailure`. Cancellation and unexpected host failures propagate
unchanged. Existing rendering overloads remain supported. See the
[report rendering guide](Documentation/ReportRendering.md).

## Compose templates explicitly

```swift
import Liquid

let output = try await LiquidEngine().render(
    template: "{% render 'card', title: title %}",
    context: ["title": "Swift & Liquid"],
    templates: ["card": "<h2>{{ title | escape }}</h2>"]
)
print(output) // <h2>Swift &amp; Liquid</h2>
```

`render` sees the original host inputs and explicit bindings while isolating caller
assignments, loop locals and counters. `include` follows Liquid's shared-scope behavior.
With `templates:`, a dynamic `include` name is evaluated before partial lookup.
The optional byte-exact registry retains its documented selection policy.
Supply partials as sources or parsed templates. HTML escaping is explicit: use
`escape` or `escape_once` when inserting text into HTML. Read the
[rendering and partials guide](https://thorfuchs.github.io/Swift-Liquid/documentation/documentation/renderingandpartials/).

## Expose host properties

Supply explicitly named, checked-Sendable asynchronous properties without
reflection or an implicit loader:

```swift
import Liquid

let product = LiquidHostObject("product", properties: [
    LiquidHostProperty("title") { "A Swift guide" }
])
let output = try await LiquidEngine().render(
    template: "{{ product.title | escape }}", hostObjects: [product]
)
print(output) // A Swift guide
```

See [host properties](Documentation/HostObjects.md) for the supported operations,
callback boundaries and differences from Shopify Drop objects.

## Supply JSON and custom filters

```swift
import Liquid

let value = try LiquidValue(parsing: #"{"name":"Ada"}"#)
if case .object(let context) = value {
    let engine = try LiquidEngine(filters: [
        LiquidFilter("greet") { value, _, _ in
            guard case .string(let name) = value else {
                throw LiquidFilterFailure("Expected a name")
            }
            return .string("Hello, " + name)
        }
    ])
    print(try await engine.render(template: "{{ name | greet | escape }}", context: context)) // Hello, Ada
}
```

The input JSON bridge rejects malformed input, duplicate keys, trailing data and
non-finite numbers. It uses `Int` and finite `Double`; supply strings for decimal
data that must remain exact. Custom filters receive typed values and belong to
one engine. Standard filters are protected. See [values and JSON](https://thorfuchs.github.io/Swift-Liquid/documentation/documentation/valuesandjson/)
and the [custom-filter contract](Documentation/CustomFilters.md).

## Inspect source and partial dependencies

```swift
import Liquid

let engine = LiquidEngine()
let summary = try engine.inspect(template: "{{ user[key] | escape }}{% render 'card' %}")
print(summary.variableRoots.joined(separator: ",")) // key,user

let graph = try engine.inspectDependencies(
    template: "{% include 'card' %}",
    templates: ["card": "{% include 'badge' %}"]
)
print(graph.nodes.count) // 2
print(graph.missingReferences.map(\.requestedName).joined(separator: ",")) // badge
```

Inspection traverses the AST without evaluating expressions, calling filters or
loading files. Reads include local variables and retained branches; they do not
constitute a required-input schema. Dependency inspection admits the whole supplied
bundle under explicit bounds and follows the renderer's name lookup rules. Missing
references and cycles are findings; they do not prove render failure or success.
Read the [inspection](Documentation/Inspection.md) and [dependency](Documentation/Dependencies.md) contracts.

## Measure a render

```swift
import Liquid

let measured = try await LiquidEngine().renderWithMetrics(
    template: "Hello, {{ name }}!", context: ["name": "Swift"]
)
print(measured.output) // Hello, Swift!
print(measured.metrics.outputBytes) // 13
```

Metrics report monotonic elapsed durations and charged operation counts. Parsed
calls omit parse duration. Ordinary rendering collects no timing; the measured
APIs share its execution and error behavior. Logical quotas are not process-memory
or wall-clock guarantees. See [metrics](Documentation/Metrics.md) and
[errors and recovery](Documentation/Errors.md).

## Use the CLI

From a checkout of an available release, build and run the executable with SwiftPM.
For a first render, create two small inputs:

```sh
printf 'Hello, {{ name | escape }}!' > greeting.liquid
printf '{"name":"Ada"}' > context.json
swift run -c release liquid render greeting.liquid --data context.json
```

The expected output is `Hello, Ada!`. For the following examples, supply your
own `page.liquid` and partial directory.

```sh
swift run -c release liquid render page.liquid --data context.json --partials ./partials --output page.html
swift run -c release liquid validate page.liquid
swift run -c release liquid inspect template page.liquid --format json
swift run -c release liquid inspect dependencies page.liquid --partials ./partials --format json
```

The CLI writes rendered bytes to stdout or the requested file and diagnostics
to stderr. `--diagnostics json` selects a bounded schema-1 diagnostic document;
`--metrics PATH` writes an independent JSON metrics file. Exit codes distinguish
usage, input, syntax, runtime, capacity and output failures. See
[CLI usage and schemas](Documentation/CLI.md) and
[migration from 2.0](Documentation/CLI-Migration-3.0.md).

## Coming from another Liquid engine?

The [peer API crosswalk](Documentation/Comparisons/README.md) maps common tasks
from Ruby Liquid, LiquidJS, Python Liquid, Rust Liquid and Fluid. It explains
partial maps, typed inputs, async rendering, recovery and extension boundaries,
with pinned sources and explicit evidence grades.

## Compared with Ruby Liquid

Shopify's Ruby engine and Swift-Liquid were run on the same machine, against the
same pinned reference and the same templates. Every chart below is generated
from retained results by [Scripts/compare_with_ruby.py](Scripts/compare_with_ruby.py);
the [method, workloads and reproduction steps](Tools/RubyComparison/README.md) are in the repository.

![Compatibility with Shopify Liquid 5.14.0: 4,738 of 5,112 liquid-spec variants match, 5 expectations also fail on Ruby, 369 not executed; all 1,098 Golden Liquid cases, 221 probes and 8 benchmark outputs match](Documentation/Images/ruby-comparison-compatibility.svg)

On commit `60f0c4c`, 4,738 of 5,112 liquid-spec variants match Ruby Liquid with
zero unexpected failures. The five remaining expectations fail on Ruby Liquid as
well ([liquid-spec issue 170](https://github.com/Shopify/liquid-spec/issues/170));
the 369 variants that need Ruby objects or unsupported parser modes were not
executed and are not counted as passes. All 1,098 Golden Liquid cases and the 221
compatibility probes pass, and the pinned Ruby reference confirms every one of
their expectations. Every benchmark template below renders byte-identical output.

![Speed relative to Ruby Liquid 5.14.0 with YJIT, per workload: parse 1.7 to 2.2 times faster; render 0.17 to 0.92 times; parse plus render 0.34 to 1.81 times](Documentation/Images/ruby-comparison-performance.svg)

Median microseconds per iteration (lower is faster):

| Workload | Parse: Ruby | Ruby + YJIT | Swift | Render: Ruby | Ruby + YJIT | Swift |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `blog` | 426.2 | 249.4 | 118.1 | 12,062.9 | 5,501.8 | 15,956.5 |
| `custom-filter` | 24.0 | 11.5 | 5.6 | 7.4 | 3.6 | 6.3 |
| `date` | 15.4 | 7.2 | 3.7 | 23.9 | 15.5 | 21.6 |
| `filter-chain` | 14.3 | 7.4 | 4.0 | 6.7 | 3.3 | 6.1 |
| `interpolation` | 10.5 | 5.3 | 2.9 | 4.1 | 1.9 | 2.4 |
| `loop` | 38.0 | 17.1 | 8.1 | 19.0 | 5.3 | 31.8 |
| `partial` | 10.7 | 7.3 | 4.2 | 12.5 | 4.8 | 5.2 |
| `table` | 115.0 | 57.7 | 26.6 | 14,543.5 | 6,475.6 | 14,766.0 |

Swift-Liquid parses 1.7–2.2× faster than Ruby with YJIT and 2.5–4.7× faster than
the Ruby interpreter. Rendering an already parsed template is slower than Ruby with
YJIT on every workload (0.17–0.92×) and between 0.6× and 2.4× of the interpreter,
so render speed is the main open performance work. One-shot parse + render is
faster than YJIT for four of the six small templates (not `date` and `loop`);
large pages such as `blog` and `table` are dominated by rendering.

Measured on 17 December 2026 on a shared cloud VM (Intel Xeon @ 2.30 GHz, 4 vCPUs,
15.7 GiB, Ubuntu 24.04.5 x86_64) with Swift 6.4.2 (release build), Ruby 4.0.1 and
`liquid` 5.14.0, six alternating rounds of 15 samples per engine. These are
same-machine ratios, not the controlled release timing described in
[Performance.md](Documentation/Performance.md). Raw samples, tool versions and
conformance digests:
[results.json](Tools/RubyComparison/Results/2026-12-17-linux-x86_64/results.json),
[compatibility.json](Tools/RubyComparison/Results/2026-12-17-linux-x86_64/compatibility.json).
To reproduce on your own machine, or on a fresh GitHub-hosted runner with the
manual [Ruby comparison workflow](.github/workflows/ruby-comparison.yml):

```sh
python3 -B Scripts/compare_with_ruby.py all --spec-path /path/to/liquid-spec \
  --reference-path /path/to/liquid --machine-label "your machine"
```

## Compatibility and independent evidence

The language authority is [Shopify's Liquid reference implementation](https://github.com/Shopify/liquid)
and its [core language documentation](https://shopify.github.io/liquid/).
Swift-Liquid targets that open-source core. The [independent liquid-spec track](Documentation/LQ1/README.md) retains the
unmodified suite verdicts and reference evidence. On the published 3.0.0 source `8a5d7ebb3847db905a3e2303be7c170666035877`, 4,738 of 4,743 selected variants
matched in a population of 5,112. Five unchanged
[reviewed reference conflicts](https://github.com/Shopify/liquid-spec/issues/170)
remain raw failures; 369 variants were not executed. The reviewed gate reports
zero unexpected failures. Exclusions and conflicts are not passes.
See the [conformance record](Documentation/Conformance.md) and
[G4 admission in PR #46](https://github.com/ThorFuchs/Swift-Liquid/pull/46).
This is a scoped result, not complete Shopify conformance.
Storefront objects, theme-only tags,
inheritance, macros, platform data loaders, document rendering and hosting services
remain outside this package's [language contract](Documentation/Language.md).

The [local conformance console](Documentation/ConformanceConsole.md) runs the
unmodified pinned JSON-RPC track and retains original case verdicts. The separate
[`liquid-spec-reviewed` lane](Tools/LiquidSpecAdapter/README.md) runs the same
track before producing a source-bound reviewed result and exclusion inventory.

The independent [Golden Liquid test suite](https://github.com/jg-rp/golden-liquid),
maintained by James Prior, contributes all **1,098 cases** from a
[pinned revision](https://github.com/jg-rp/golden-liquid/tree/65c2f76ea64ef20647c295b000df5fcd9fc471cd).
The complete fixture bytes, original license, checksum and parser-mode metadata
are retained. This corpus is separate from
[Shopify's own upstream tests](https://github.com/Shopify/liquid/tree/4e39ae4cc3da73921923c0669e0fc84a66b2f696/test).

Release qualification also compares authored probes and date grammar behavior
with pinned Ruby Liquid. Receipts distinguish successful renders, parsed cases,
expected and recovered errors, supported-year boundaries and reference failures.
Swift Testing exercises public contracts, quotas, cancellation, concurrent reuse
and graph relationships; independent consumers and CLI/schema checks cover package
integration. AddressSanitizer and ThreadSanitizer qualify separate safety concerns.
Test counts alone do not establish complete conformance. See the
[conformance record and pins](Documentation/Conformance.md).

```sh
python3 -B Scripts/ci.py --lane native
python3 -B Scripts/ci.py --lane safety
python3 -B Scripts/ci.py --lane docs
```

Performance evidence retains workloads, sample distributions, checksums, compiler
and source identity. Review [methodology](Documentation/Performance.md),
[variance and cancellation observations](Documentation/MeasuredMaintenance.md) and the
[released qualification archives](https://github.com/ThorFuchs/Swift-Liquid/releases).
No inherited speedup, zero-overhead or process-memory claim is made.

Historical results remain source-bound and separate from the published 3.0.0
qualification. See the [development operating policy](Documentation/Maintenance.md).
A passing correctness workflow does not establish complete conformance or replace
controlled timing, review and release admission.

## Documentation and community

- [Documentation site](https://thorfuchs.github.io/Swift-Liquid/), [API reference](https://thorfuchs.github.io/Swift-Liquid/documentation/liquid/) and [guide index](Documentation/README.md)
- [Contributing](CONTRIBUTING.md), [community standards](CODE_OF_CONDUCT.md), [support](SUPPORT.md) and [private security reporting](SECURITY.md)
- [Contribution isolation](Documentation/ContributionIsolation.md) and [package discovery](Documentation/PackageDiscovery.md)
- [Adversarial testing and structured evidence](Documentation/Testing.md)
- [Architecture and provenance](Documentation/Architecture/README.md), [documentation tooling](Documentation/DocumentationTooling.md) and [quality sprints](Documentation/QualityRoadmap.md)
- [Changelog](CHANGELOG.md), [release process](RELEASING.md) and [adopted feature roadmaps](Documentation/README.md)

## License and credits

Original Swift-Liquid contributions are [Apache-2.0](LICENSE). The engine is adapted
from [RhoeLiquid](https://github.com/RhoePlatform/RhoeLiquid); upstream Apache notices
are preserved. Golden Liquid fixtures retain their MIT license, and Ruby Date/Time
adaptations retain the applicable BSD terms. See [NOTICE](NOTICE),
[third-party notices](THIRD_PARTY_NOTICES.md) and the
[extraction manifest](Documentation/Architecture/ExtractionManifest.json).
