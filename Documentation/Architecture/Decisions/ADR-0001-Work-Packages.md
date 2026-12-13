# ADR-0001 implementation plan: Swift-Liquid 4.0 work packages

Status: planned (2026-12-13); open decisions resolved by the maintainer the same day. Implements
[ADR-0001](ADR-0001-Swift-JSON-Core-Dependency.md). Each package lands as its own pull
request against `main`, passes `Scripts/ci.py` for the lanes it touches, and records its
adaptations in `Documentation/Architecture/ExtractionManifest.json`. Nothing here is
published until WP8's release gates pass and the maintainer requests publication.

Order: WP0 runs in Swift-JSON and can start at once. WP1 is the foundation for all
Swift-Liquid packages. WP2 to WP5 follow in order: WP3 and WP4 may run in parallel after
WP2. WP6 and WP7 close documentation and evidence, and WP8 qualifies the release.

```
WP0 ─┐
     ├─ WP1 ─ WP2 ─┬─ WP3 ─┐
     │             ├─ WP4 ─┼─ WP5 ─ WP6 ─ WP7 ─ WP8
     │             └───────┘
```

## WP0: Swift-JSON platform declarations (Swift-JSON repository)

- Declare `.tvOS(.v18)`, `.watchOS(.v11)`, `.visionOS(.v2)` next to macOS 15 / iOS 18,
  and qualify the `JSON` product on those simulators.
- Release as Swift-JSON 1.13.0 (or the next minor). Swift-Liquid requires that release
  (`from: "1.13.0"`), not `1.12.1` (decision D1).
- Exit: Swift-JSON CI is green for all five Apple platforms and Linux, and a tag exists.
- WP1 can start against `1.12.1` while WP0 is in flight. 4.0 is not released until the
  requirement names the WP0 release.

## WP1: Manifest, platform floors and qualification gates

Scope: the dependency exists and every gate knows about it. No behavior changes yet.

- `Package.swift`: add
  `.package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: …)`; add
  `.product(name: "JSON", package: "swift-json")` to `Liquid` and `LiquidCLI`; set
  platforms to macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2. Keep one library and one
  executable product.
- `Scripts/public_check.py`: replace the `dependencies: []` assertion with an exact
  allow-list. Exactly one package (identity `swift-json`, that URL) and exactly the `JSON`
  product may appear. Anything else fails.
- `Scripts/check_installation.py`: replace the `dependencies != []` rejection with the same
  allow-list. The consumer build resolves Swift-JSON, and the lane records the resolved
  revision from `Package.resolved` in its receipt.
- Archive lane: the clean extraction resolves Swift-JSON over the network. Record the
  resolved revision, and fail if it differs from the checkout's `Package.resolved`.
  `Package.resolved` is committed for reproducible evidence (decision D2). The library
  requirement itself stays range-based.
- Platforms lane (`Scripts/check_platforms.py`): build `Liquid`, with Swift-JSON, for every
  declared simulator triple at the new floors.
- `Scripts/ci.py source_snapshot()`: add `Package.resolved`. Check `.gitignore` too.
- Examples (9 manifests) and the Tools manifests: raise `.macOS(.v14)` to `.v15`. Move
  `Tools/SchemaQualification` from Swift-JSON 1.3.0 to the same version as the root.
- `AGENTS.md`: the rule already states the 4.0 graph. Confirm it once the manifest lands.
- Exit evidence: native, archive, installation, platforms and Linux lanes are green.
  A planted second dependency, or a second Swift-JSON product, fails `public_check` and
  `installation`.

## WP2: Core JSON bridge and number rule

Scope: the semantic core of ADR-0001.

- New `Sources/Liquid/LiquidValue+JSON.swift`:
  - `LiquidValue(_ json: JSON, numbers: LiquidJSONNumberPolicy = .exact) throws`
  - `JSON(_ value: LiquidValue)`, which is total; non-finite Double cannot occur by
    construction.
  - `LiquidValue(parsing: some Collection<UInt8>, limits: JSONLimits = .balanced, numbers:)`
- `LiquidJSONNumberPolicy`: by default only an exact `Int` or a finite `Double` converts,
  otherwise the conversion throws. Named lossy policies are opt-in, for example
  `.nearestDouble`. Every rejection names a JSON Pointer.
- `LiquidJSONError`: keep the type and add `line`, `column` and `pointer`. Keep the byte
  `offset` for source compatibility. Map Swift-JSON's parse, limit and duplicate-key errors
  onto it.
- Remove the private `LiquidJSONReader` from `Sources/Liquid/LiquidJSON.swift`.
  `LiquidValue(json: String)` stays, marked
  `@available(*, deprecated, renamed: "LiquidValue(parsing:)")`, and forwards to the
  Swift-JSON parser under the default rule. This is the documented behavior change:
  integers outside `Int` now throw instead of becoming `Double`.
- Tests:
  - number boundaries: `Int.min`, `Int.max`, ±1 beyond them, `1e308`, `1e309`,
    `-0`, `0.1`, `1.0`, `1E2`, 20-digit integers;
  - each lossy policy;
  - pointer paths into nested arrays and objects, including `~0`/`~1` escaping;
  - duplicate keys, depth limits, trailing data;
  - deprecated-API parity for every input the 3.0 reader accepted within range.
- Exit: the HistoricalOracle and fixture conformance counts are unchanged. Old-reader
  versus new-reader results match for all in-range corpus inputs (a differential test).

## WP3: Encodable bridge and JSON context overloads

- `LiquidValue(encoding: some Encodable, numbers:)` through `JSONValueEncoder`.
- Render entry points that accept `JSONObject` as context, through one generic or
  protocol-based context path rather than 32 new overloads (decision D4): survey the ~32 existing `LiquidEngine`
  overloads, and add the smallest set that covers render, render-to-stream and
  dependency/inspection calls. The public API diff must justify each addition.
- Keep `Sendable` checked; render state stays invocation-owned.
- Tests: public consumer tests that render with a `JSON` context and with an `Encodable`
  model, so the CLI does not provide the only coverage.

## WP4: JSON projections of reports and diagnostics

- `JSON` projections (for example `var json: JSON`) for the public report, diagnostic,
  metrics and dependency-graph types that the CLI serializes today.
- The projections must reproduce the existing schemas
  (`Documentation/Schemas/dependencies-v1.json`, the CLI diagnostics and metrics formats)
  byte-for-byte under the same key ordering. Golden tests compare against the 3.0 output.

## WP5: CLI migration

- `--data`: read through `JSONParser` with an explicit `JSONLimits` profile and keep the
  8 MiB input cap. Errors report file, line, column and pointer.
- Optional `--data-pointer /path`: select a context subtree by JSON Pointer. This is not a
  4.0 release blocker (decision D3). It ships in 4.0 only if WP5 finishes with room;
  otherwise it moves to 4.1.
- Replace all six `JSONSerialization` call sites, which use the WP4 projections and
  `JSONWriter`:
  - `CLIDiagnostics.swift:165`
  - `DependencyCommand.swift:44` and `:48`
  - `LiquidCommand.swift:121` and `:125`
  - `MetricsFile.swift:78`
- Keep output byte-identical where a schema is published: sorted keys, unescaped slashes,
  pretty versus compact, and a trailing newline.
- Exit: the CLI golden tests are unchanged, apart from documented error-message
  improvements. `CLIDiagnosticProjectionTests` pass.

## WP6: Public API baseline, inventories and documentation

- Public API: create a 4.0 baseline next to `Documentation/PublicAPI-1.3.0.json`, and
  update `Scripts/documentation_catalog.py`'s pinned baseline and SHA-256 deliberately.
  The diff lists every addition, deprecation and behavior change.
- `TestInventory.json` and any count-bearing documents: update them from measured runs,
  never by hand.
- Docs:
  - README requirements and tagline
  - `Documentation/PackageDiscovery.md`
  - Architecture README
  - DocC GettingStarted, with a new "JSON contexts" article
  - CustomFilters, where values are discussed
  - Comparisons
  - `CONTRIBUTING.md` (the dependency rule now in force)
- Migration guide `Documentation/Releases/4.0-Migration.md`. It covers:
  - the platform floors;
  - the new dependency;
  - deprecated `LiquidValue(json:)` and its number-rule change, with before/after
    examples;
  - the new error fields;
  - CLI changes.

## WP7: Evidence and change register

- `Documentation/Releases/4.0-Change-Register.md`, in the 3.0 format: every public change
  with its test, its ADR reference and its compatibility class.
- The number-boundary, differential and installation evidence required by ADR-0001's
  "Required evidence" section, stored with checksums like the 3.0 evidence.
- `ExtractionManifest.json` entries for WP1 to WP5.

## WP8: Release qualification 4.0.0

- All lanes, including performance and matched-performance. Compare render and parse
  benchmarks against 3.0.0. No speedup is claimed without measured release benchmarks. A
  regression in the `--data` path or the context bridge must be explained or fixed.
- `Documentation/Releases/4.0.0.md` and the CHANGELOG section.
- Swift-JSON revision recorded in the release evidence.
- Publication only on the maintainer's explicit request.

## Decisions (resolved 2026-12-13)

The maintainer adopted the recommendation for each open point.

| ID | Decision | Applies to |
| --- | --- | --- |
| D1 | Swift-Liquid 4.0 requires the Swift-JSON release from WP0, so that the declared platform floors match. `1.12.1` is only an interim baseline during development | WP0, WP1, WP8 |
| D2 | `Package.resolved` is committed and checked by the archive and installation lanes | WP1 |
| D3 | `--data-pointer` is optional for 4.0: it ships if WP5 has room, otherwise in 4.1 | WP5 |
| D4 | JSON contexts use a single generic context path, not one overload per existing entry point. The WP3 survey fixes the exact signature, and the public API diff justifies it | WP3, WP6 |
