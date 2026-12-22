# Getting started

Install one library, supply a typed context and render a Liquid template.

## Add the package

Swift-Liquid requires Swift tools/compiler 6.4 or later and Swift language mode 6.
Add `https://github.com/ThorFuchs/Swift-Liquid.git` to your SwiftPM dependencies,
select the [latest release](https://github.com/ThorFuchs/Swift-Liquid/releases/latest) and add the `Liquid` product to your target.
For Xcode projects, use File > Add Package Dependencies with the same repository
URL. Through 3.0.0 the root package has no package dependencies; from 4.0 its only
dependency is [Swift-JSON](https://github.com/ThorFuchs/Swift-JSON) (`JSON` product). See the
[installation examples](https://github.com/ThorFuchs/Swift-Liquid#installation)
for complete manifest fragments. The
[package discovery guide](https://github.com/ThorFuchs/Swift-Liquid/blob/main/Documentation/PackageDiscovery.md)
provides clean CLI checkout commands, the published-URL installation gate and
package-index status.

3.0.0 declares macOS 14, iOS 17, tvOS 17, watchOS 10 and visionOS 1 minimums.
From 4.0 the minimums are macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2;
see the [4.0 migration guide](https://github.com/ThorFuchs/Swift-Liquid/blob/main/Documentation/Releases/4.0-Migration.md).
The published 3.0.0 source completed native and safety qualification on
macOS ARM64 and Ubuntu 24.04.5 LTS on x86_64 and ARM64, using Swift 6.4.2.
Four Apple simulator SDKs have compilation gates; those are not device runtime
tests. On `main` (4.0), the library tests and the `liquid` CLI also run on WebAssembly
(`wasm32-unknown-wasip1`) under wasmtime in a required CI job; 3.0.0 makes no WASI
claim. Browser hosting is not qualified. The
[G4 admission](https://github.com/ThorFuchs/Swift-Liquid/pull/46)
identifies the exact release source and evidence limits. Fresh public-URL
library and CLI installation was also verified after publication.

## Render typed values

```swift
import Liquid

let output = try await LiquidEngine().render(
    template: "Hello, {{ name | upcase }}!",
    context: ["name": "Swift"]
)
```

``LiquidObject`` and ``LiquidValue`` accept native Swift literals. Only null and
false are falsy. Use ``LiquidTemplate`` to retain a parsed template for repeated
renders. Engines, parsed templates and inputs have checked Sendable conformance;
each invocation creates its own mutable work.

HTML escaping is explicit. Use `escape` or `escape_once` for text inserted into
HTML. Supply partials by name instead of relying on implicit loading. Begin with
<doc:RenderingAndPartials> and <doc:ValuesAndJSON>, then read
<doc:LimitsAndConcurrency> and <doc:ErrorRecovery> before selecting host policies.

## Choose the operation you need

- Render normally for complete output; choose <doc:ReportRendering> for typed
  diagnostics, explicit composition, recovery and optional metrics.
- Configure typed callbacks with <doc:CustomFilters> or expose explicit
  application capabilities with <doc:HostCapabilities>.
- Use <doc:ExactTemplateRegistry> when partial names need byte-exact identity.
- Inspect syntactic reads with <doc:TemplateInspection>.
- Inspect an explicit partial bundle with <doc:PartialDependencies>.
- Collect elapsed durations and charged counts with <doc:RenderMetrics>.
- Use the same engine from the terminal with <doc:CommandLine>.

The bar above these pages names the documented version: a release, or a
development build of `main`. Each
[release](https://github.com/ThorFuchs/Swift-Liquid/releases) includes a compiled
DocC archive for its exact qualified source.
