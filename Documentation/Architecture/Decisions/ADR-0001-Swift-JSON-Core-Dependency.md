# ADR 0001: Swift-JSON as the core JSON foundation

- Status: accepted by the maintainer on 2026-12-13; implementation targets 4.0.0
- Supersedes: [E5 optional Swift-JSON fidelity bridge](../../LQ1/Decisions/E5-json-fidelity.md)
  in its "no core dependency" conclusion. E5's fidelity requirements remain in force.
- Changes the contributor invariant "keep the root dependency graph empty" (see [AGENTS.md](../../../AGENTS.md)).

## Context

Swift-Liquid 3.0 has no package dependencies. JSON enters through a private reader
behind `LiquidValue(json: String)`. The CLI reads `--data` through it and writes
diagnostics, inspection, dependency and metrics documents with `JSONSerialization`.
The private reader preserves member order and Unicode scalar keys and rejects
duplicate keys, trailing data and nesting beyond 128 levels. It also has these
documented gaps:

- An integer outside `Int` silently becomes a finite `Double` and loses precision.
- Input is `String` only, without byte, node or work limits.
- Errors report a byte offset, without line and column.
- There is no path from an `Encodable` model to a render context.

[Swift-JSON](https://github.com/ThorFuchs/Swift-JSON) is a first-party package that
is becoming a foundation of the maintainer's package ecosystem. Its `JSON` product
(1.12.1) has no package dependencies, is built and tested on Linux, and was verified
to build with Swift 6.4.2 on Ubuntu 24.04 x86_64. It provides these features:

- **Value type:** an order-preserving, `Sendable` value with exact `JSONNumber`s.
- **Explicit conversions:** to integers, `Double` and `Decimal`, with a chosen policy.
- **Bounded operations:** a parser and writer with finite `JSONLimits` profiles and
  cancellation, plus operation reports.
- **Navigation and presence:** JSON Pointer, and presence checks that tell absent,
  null and value apart.
- **Codable bridge:** an `Encodable` bridge that uses no reflection.

The separate companion package that E5 proposed would keep two JSON value domains
in the ecosystem and leave the `liquid` CLI on the weaker reader.

## Decision

1. The root package depends on Swift-JSON and uses only its `JSON` product in the
   `Liquid` and `LiquidCLI` targets. Any other product, and any other package,
   needs a separate decision.
2. The platform floors rise to macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2.
   macOS and iOS match Swift-JSON; tvOS, watchOS and visionOS use the same OS
   generation. This is a breaking change, so the work ships as Swift-Liquid 4.0.0.
3. Swift-JSON's `JSON` is the public JSON interchange type for contexts, reports and
   CLI documents. `LiquidValue` stays Liquid's evaluation value domain: `Int64`
   (per [ADR 0003](ADR-0003-Platform-Independent-Integer-Domain.md)), finite `Double`, strings, booleans, arrays, ordered objects and `nil`.
4. Number conversion is explicit and never silent. By default, a number converts
   only when it is exactly representable as `Int64` (amended by ADR 0003) or as a finite `Double`; any
   other number is a typed input error that names its JSON Pointer. Lossy policies
   are opt-in and clearly named. The maintainer confirmed this default on 2026-12-13.
   Decision D9 (2026-12-14) makes "exactly representable" precise: a number spelled
   without a fraction or exponent is an integer and must fit `Int64` exactly; a number
   spelled with a fraction or exponent becomes the nearest finite `Double`, as in 3.0,
   so `0.1` converts and `1e309` throws.
5. Liquid does not re-export the `JSON` module. Callers import `JSON` where its
   types appear in their code.

## Consequences

**Public API, proposed for the 4.0 RFC:**

- `LiquidValue(_ json: JSON, numbers:)` and `JSON(_ value: LiquidValue)`.
- `LiquidValue(parsing:limits:numbers:)` for `String`, `Data` and `[UInt8]`. It
  replaces the private reader, and its errors carry a line, a column and a pointer.
- `LiquidValue(encoding:numbers:)` through Swift-JSON's `JSONValueEncoder`.
- Render, report and inspection overloads that accept `JSONObject` contexts. The
  existing `LiquidValue` overloads remain.
- Typed reports, diagnostics, metrics and dependency graphs gain a `JSON`
  projection that matches their published schemas.

**CLI:**

- `--data` is read with Swift-JSON limits and reports line and column.
- Selecting a subtree with a JSON Pointer is considered for 4.0.
- Machine-readable documents are written with `JSONWriter`. The schema contracts
  stay; any byte-level change is listed in the 4.0 CLI migration guide.

**Platforms:**

- The floors are macOS 15, iOS 18, tvOS 18, watchOS 11 and visionOS 2.
- Swift-JSON does not declare tvOS, watchOS or visionOS yet. Simulator compilation
  gates must show that its `JSON` product builds for each of them, and Swift-JSON
  should declare the same floors.
- Linux qualification continues on Ubuntu 24.04.

**Qualification:**

- `Scripts/public_check.py` replaces its empty-graph assertion with an exact
  allow-list: one package, one product per target, and the version requirement
  below.
- The installation lane verifies public-URL resolution of both packages.
- The clean archive lane needs network access to resolve the pinned dependency.
- Release evidence records the resolved Swift-JSON version and revision.

**Version requirement:**

- Up to the next major version, so applications that already use Swift-JSON resolve one
  shared copy.
- The 4.0 minimum is the Swift-JSON release that declares tvOS 18, watchOS 11 and
  visionOS 2: 1.13.0 (work-package decision D1; `1.12.1` was the interim baseline
  during development). 4.0.0 requires 1.14.0, the first release with Swift-JSON's
  parser performance work (maintainer decision, 2026-12-16). 4.0.2 admits
  `"1.14.0"..<"3.0.0"`, so Swift-JSON 2 applications share one copy (maintainer decision,
  2026-12-20); the `swift-json-2` CI lane tests the newest admitted 2.x release.
- `Package.resolved` is committed and checked by the archive and installation lanes
  (decision D2).
- Raising the minimum is a reviewed change with its own qualification.

**Documentation:**

The following documents describe the dependency-free package and change when
the implementation lands:

- README, Architecture, CONTRIBUTING and package discovery;
- the custom-filter and measured-maintenance guides;
- the DocC landing page.

Historical records keep their wording.

**Out of scope:** this decision does not add a `json` output filter, JSONPath or
JSON Schema validation to the core. Each needs its own scope decision.

## Required evidence for 4.0

- Conversion tests at `Int64.min`, `Int64.max` and their neighbours, and for integers
  beyond 2^53.
- Conversion tests for decimal and exponent extremes, underflow and signed zero,
  and every number policy.
- Tests for scalar-distinct and duplicate keys, nesting and byte limits,
  cancellation, and a round trip of every `LiquidValue` case.
- Native, safety, docs, platform, installation and archive lanes on macOS; the
  native lane on Linux; and simulator compilation gates for every declared Apple
  platform.
- Public consumers built against the published Swift-JSON release, with the
  resolved revision recorded.

## Resolved items

The maintainer resolved the remaining questions on 2026-12-13:

- **No string policy:** there is no opt-in policy that converts out-of-range
  integers to strings. Applications that need such values supply them as JSON strings.
- **Old reader API:** `LiquidValue(json: String)` remains in 4.0 as a deprecated
  convenience. It forwards to the Swift-JSON parser under the default number rule,
  so an integer that is not exactly representable now throws instead of becoming
  a rounded `Double`. The 4.0 migration guide documents the change, and the
  deprecation names the replacement.

## Amendment 2026-12-26: JSONSchema for typed templates

The maintainer decided that typed templates (#110, released in 4.2 instead of 4.3) evaluate and validate host
JSON Schemas with Swift-JSON's `JSONSchema` product instead of a schema reader of
their own. The `Liquid` target may therefore depend on `JSONSchema` as well as
`JSON`; no other target and no other Swift-JSON product is admitted. The product
exists with the same API in 1.14 and 2.x, so the version range is unchanged.
`Scripts/package_boundary.py` enforces the rule.

## Implementation plan

The work packages for 4.0 are in [Swift-Liquid-4.0-Work-Packages.md](Swift-Liquid-4.0-Work-Packages.md).
