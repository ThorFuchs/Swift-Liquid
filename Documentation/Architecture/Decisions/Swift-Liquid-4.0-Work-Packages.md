# Swift-Liquid 4.0 implementation plan: work packages

Status: planned (2026-12-13); open decisions resolved by the maintainer the same day. Implements
[ADR-0001](ADR-0001-Swift-JSON-Core-Dependency.md) (WP0 to WP8) and
[ADR-0002](ADR-0002-Jekyll-Compatibility-Profile.md) (WP9 to WP13, released in 4.1 per
decision D10), and plans WebAssembly
qualification under [ADR-0003](ADR-0003-Platform-Independent-Integer-Domain.md)
(WP14 to WP16). Each package lands as its own pull
request against `main`, passes `Scripts/ci.py` for the lanes it touches, and records its
adaptations in `Documentation/Architecture/ExtractionManifest.json`. Nothing here is
published until WP8's release gates pass and the maintainer requests publication.

Order: WP0 runs in Swift-JSON and can start at once. WP1 is the foundation for all
Swift-Liquid packages. WP2 to WP5 follow in order: WP3 and WP4 may run in parallel after
WP2. WP14 (the `Int64` domain) lands before WP2, because the JSON number rule depends on
it. WP6 and WP7 close documentation and evidence, and WP8 qualifies the release.

```
WP0 ─┐
     ├─ WP1 ─ WP14 ─ WP2 ─┬─ WP3 ─┐
     │                    ├─ WP4 ─┼─ WP5 ─ WP6 ─ WP7 ─ WP8
     │                    └───────┘        ▲      ▲
WP9 (hooks, after WP1) ─ WP10 ─ WP11 ─ WP12 ─ WP13 ─┘
WP15 (WASI portability, after WP14) ─ WP16 ─────────┘
```

WP6, WP7 and WP8 cover the WebAssembly packages too: one API baseline, one change
register, one release qualification. Decision D10 (2026-12-14) takes WP9 to WP13 out of
4.0.0: they ship as `LiquidJekyll` in 4.1 with their own baseline, register and
qualification, and 4.0.0 does not wait for them.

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
- Status (2026-12-13): implemented against Swift-JSON 1.12.1.
  - Linux: library, CLI and tests build with `-warnings-as-errors`; the native lane runs
    on CI. The macOS lanes (archive, installation, platforms) run on CI only.
  - The allow-list lives in `Scripts/package_boundary.py` and is shared by `public_check`
    and `installation`; its self-test plants a second package, a second product and a
    second resolved pin, and each fails.
  - The installation lane qualifies the published 1.3.0 anchor, whose graph is empty.
    It accepts that graph for anchors before 4.0 and requires the allow-list from 4.x on;
    the Swift-JSON revision appears in its receipt once a 4.x anchor is published.

## WP2: Core JSON bridge and number rule

Scope: the semantic core of ADR-0001.

- New `Sources/Liquid/LiquidValue+JSON.swift`:
  - `LiquidValue(_ json: JSON, numbers: LiquidJSONNumberPolicy = .exact) throws`
  - `JSON(_ value: LiquidValue)`, which is total; non-finite Double cannot occur by
    construction.
  - `LiquidValue(parsing: some Collection<UInt8>, limits: JSONLimits = .balanced, numbers:)`
- `LiquidJSONNumberPolicy`: by default only an exact `Int64` or a finite `Double` converts,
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
  - number boundaries: `Int64.min`, `Int64.max`, ±1 beyond them, `1e308`, `1e309`,
    `-0`, `0.1`, `1.0`, `1E2`, 20-digit integers;
  - each lossy policy;
  - pointer paths into nested arrays and objects, including `~0`/`~1` escaping;
  - duplicate keys, depth limits, trailing data;
  - deprecated-API parity for every input the 3.0 reader accepted within range.
- Exit: the HistoricalOracle and fixture conformance counts are unchanged. Old-reader
  versus new-reader results match for all in-range corpus inputs (a differential test).

- Status (2026-12-14): implemented against Swift-JSON 1.12.1, with these settled details:
  - The default policy is `LiquidJSONNumberPolicy.standard` (decision D9): a number
    spelled without a fraction or exponent must fit `Int64`; a fraction or exponent
    becomes the nearest finite `Double`, as in 3.0. Swift-JSON's own `.exact` Double
    projection rejects `0.1`, so it is not the default. `.nearestDouble` is the lossy
    opt-in for out-of-range integers.
  - The policy is a struct with static members, so later policies are additive.
  - `JSON(_:limits:)` throws instead of being total: `LiquidValue.number` can hold a
    non-finite `Double`, and Swift-JSON limits apply to the constructed value. Errors
    name the JSON Pointer.
  - `LiquidJSONError` keeps `byteOffset` and `message` and adds `line`, `column` (Unicode
    scalars, computed from the byte offset because Swift-JSON's core parser reports
    only the offset) and `pointer`.
  - `-0.0` keeps its sign from the spelling, because Swift-JSON keeps one zero identity.
  - The 3.0 reader survives only as a frozen test oracle
    (`Tests/LiquidTests/HistoricalJSONReader.swift`) for the differential test.

## WP3: Encodable bridge and JSON context overloads

- `LiquidValue(encoding: some Encodable, numbers:)` through `JSONValueEncoder`.
- Render entry points that accept `JSONObject` as context, through one generic or
  protocol-based context path rather than 32 new overloads (decision D4): survey the ~32 existing `LiquidEngine`
  overloads, and add the smallest set that covers render, render-to-stream and
  dependency/inspection calls. The public API diff must justify each addition.
- Keep `Sendable` checked; render state stays invocation-owned.
- Tests: public consumer tests that render with a `JSON` context and with an `Encodable`
  model, so the CLI does not provide the only coverage.

- Status (2026-12-14): implemented, with these settled details:
  - D4 resolution: the single context path is `LiquidObject(_ json: JSONObject, numbers:)`
    and `LiquidObject(encoding:options:numbers:)`. No `LiquidEngine` overload is added:
    all of the existing render, report, metrics, diagnostics and inspection entry points
    take a `LiquidObject`, so one conversion covers them. A converted context is
    reused across renders, where a JSON overload would convert on every call. The
    survey found 32 context-taking entry points, so per-entry-point overloads would
    have doubled them.
  - `LiquidValue(encoding:options:numbers:)` takes Swift-JSON's `JSONCodingOptions`
    for limits and the date strategy.
  - Content Collections additions (agreed 2026-12-13):
    `LiquidSystemEnvironment(_ json: JSONObject, numbers:, limits:)` admits each member
    as one `.ordinary` root, converted once and counted once, with JSON Pointer errors.
    `LiquidSystemEnvironment.Limits.site` admits a 1,000-entry site that the default
    rejects (test with 2,000-entry headroom). `LiquidLimits.site` is the matching render
    budget, because each render counts the whole bridged environment against
    `contextValues` (Content Collections measurement, 2026-12-14). `LiquidJSONNumberPolicy.shortestRoundTrip`
    matches the adapter's lossless rule, so the adapter can drop its own conversion.
  - Tests: `JSONContextTests` render Encodable models and `JSONObject` contexts through
    the public API, admit JSON system roots, and qualify the `.site` profile.

## WP4: JSON projections of reports and diagnostics

- `JSON` projections (for example `var json: JSON`) for the public report, diagnostic,
  metrics and dependency-graph types that the CLI serializes today.
- The projections must reproduce the existing schemas
  (`Documentation/Schemas/dependencies-v1.json`, the CLI diagnostics and metrics formats)
  byte-for-byte under the same key ordering. Golden tests compare against the 3.0 output.

- Status (2026-12-14): implemented. `json` projections exist on `LiquidTemplateInspection`,
  `LiquidDependencyNodeID`, `LiquidDependencyEdge`, `LiquidDependencyInspection` and
  `LiquidRenderMetrics`. CLI diagnostics are built from errors inside the CLI and move
  with WP5. Findings:
  - Written compactly with `JSONWriter(keyOrder: .insertion, numberStyle: .preserved)`,
    each projection is byte-identical to the 3.0 CLI's compact `JSONSerialization` output.
    Golden tests use frozen copies of the 3.0 builders as the oracle.
  - Swift-JSON writes `JSONNumber(integer:)` in normalized form (`40` becomes `4e1`).
    Projections and `JSON(_ value: LiquidValue)` therefore keep each integer's decimal
    spelling, and writers use the `.preserved` number style.
  - Pretty output cannot match 3.0 byte for byte. Foundation writes `"key" : value` and
    a blank line inside empty containers, and on Linux it sorts keys case-insensitively.
    Swift-JSON writes `"key": value` and `{}`/`[]`. Member order matches for the CLI's
    ASCII schemas. Decision D11: WP5 moves the pretty CLI output to the Swift-JSON
    format.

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

- Status (2026-12-14): implemented, including `--data-pointer` (D3). Findings:
  - `--data` uses `LiquidValue(parsing:limits:)` with the balanced limits named in
    `CLIJSON.dataLimits`; errors carry the input name plus byte, line and column, or a pointer.
  - Compact output goes through `JSONCanonicalWriter` (RFC 8785). For the CLI's ASCII-key
    schemas its bytes equal 3.0's `JSONSerialization` output, including the short escapes
    `\b \t \n \f \r`; `JSONWriter` would write `\u0008` instead. `CLIJSONTests` checks
    this against `JSONSerialization` as the oracle.
  - Pretty output uses `JSONWriter` with indentation 2, scalar key order and preserved
    numbers (D11). It also writes control characters as `\u00XX`.
  - Metric duration overflow stays a CLI output failure (exit 7): the CLI checks
    durations before calling `LiquidRenderMetrics.json`.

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

- Status (2026-12-14): implemented. Findings:
  - The baseline holds 422 declarations, extracted with Swift 6.4.2 from the WP5 head
    (3a5d164); WP8 confirms it against the release commit.
  - The diff is taken against 3.0.0, not 1.3.0: `Documentation/PublicAPI-3.0.0.json` was
    extracted from the 3.0.0 tag. 3.0.0 kept every 1.3.0 declaration. Against 3.0.0, the
    WP14 register missed three `Int64` changes (`LiquidHostIndexKey.integer`,
    `LiquidHostNode.init(integerValue:properties:)`, `LiquidHostObject.init(_:numberValue:)`),
    which the 1.3.0 baseline could not see; `REVIEWED_BREAKS` now lists all five.
  - `JSON.init(_:limits:)` lives in the `Liquid@JSON` symbol graph, which the gate and
    DocC did not read; both include Liquid's extension graphs now.
  - On Linux, `Date` in precise identifiers is mangled through FoundationEssentials. The
    catalog maps it to the Foundation spelling, so the docs lane passes on Linux too.
  - Count-bearing documents updated from the native lane run: 494 functions, 2,558
    parameterized cases, 34 thread-profile functions.

## WP7: Evidence and change register

- `Documentation/Releases/4.0-Change-Register.md`, in the 3.0 format: every public change
  with its test, its ADR reference and its compatibility class.
- The number-boundary, differential and installation evidence required by ADR-0001's
  "Required evidence" section, stored with checksums like the 3.0 evidence.
- `ExtractionManifest.json` entries for WP1 to WP5.

- Status (2026-12-14): implemented. Findings:
  - Of ADR 0001's required tests, the WP2 tests lacked the neighbours of `Int64.min` and
    `Int64.max`, exact integers beyond 2^53, the smallest subnormal and largest finite
    `Double`, signed underflow, scalar-distinct keys, byte limits, cancellation and a
    round trip under every policy. `JSONNumberBoundaryTests` adds them; all passed first
    time apart from one off-by-one in the test's own byte count.
  - The evidence is recorded by `Scripts/record_4_0_evidence.py`, which only accepts a
    passed native and wasi run on the same clean source. macOS lanes and simulator gates
    stay CI evidence and are bound to the release source in WP8.
  - Manifest entries now exist for WP1 to WP7 and WP14 to WP16.
  - `cancellationStopsParsing` matches the native lane's adversarial selector, so it joins
    `adversarialFunctions` (48). Counts: 502 functions, 2,558 cases, 34 thread functions.

## WP8: Release qualification 4.0.0

- All lanes, including performance and matched-performance. Compare render and parse
  benchmarks against 3.0.0. No speedup is claimed without measured release benchmarks. A
  regression in the `--data` path or the context bridge must be explained or fixed.
- `Documentation/Releases/4.0.0.md` and the CHANGELOG section.
- Swift-JSON revision recorded in the release evidence.
- Publication only on the maintainer's explicit request.
- Status (2026-12-16): Swift-JSON `from: "1.13.0"` (resolved `7ee839c`) in the root, every
  example consumer and tool; release notes `Documentation/Releases/4.0.0.md`. Render and
  parse are on par with 3.0.0 (Linux, unchanged harness). The `--data` path is 5x slower on
  Swift-JSON 1.13.0 and on par with Swift-JSON `main`, so the minimum moves to the first
  Swift-JSON release with its parser performance work before publication.
- Status (2026-12-19): Swift-JSON `from: "1.14.0"` everywhere; the render performance work
  merged after WP7 ships in 4.0.0 (D12); release notes, CHANGELOG section, CLI identity
  `4.0.0` and the 4.0 evidence are updated on the release candidate.

## WP9: Core hooks and the `LiquidJekyll` product

- `Package.swift`:
  - add the second library product `LiquidJekyll`;
  - add Swift-GFM (`SwiftGFM`) and Swift-Highlight (`SwiftHighlight`) for that target only;
  - extend the allow-lists of `public_check` and `check_installation` to exactly the
    table in ADR-0002.
- Core hooks with `package` access only:
  - a profile-aware tag parser (Jekyll `include` syntax, `include_relative`, `link`,
    `post_url`, `highlight`);
  - filter resolution that a profile can override;
  - include resolution through the existing template registry and resolver.
- `LiquidExtensionProfile`: add the Jekyll profile as a new static value (the type became
  an extensible struct in 4.0.0, maintainer decision 2026-12-16).
- Remove the unreachable non-standard `slugify` helper from the core renderer.
- `AGENTS.md` and `CONTRIBUTING.md`: "one library product" becomes exactly `Liquid` and
  `LiquidJekyll`.
- Exit:
  - A consumer of `Liquid` alone builds neither `GitHubCMark` nor `SwiftHighlight`
    (installation lane).
  - The core's conformance counts are unchanged.
- Cross-repository: Swift-Highlight declares tvOS 18, watchOS 11 and visionOS 2.

## WP10: Jekyll reference lane

- A pinned Ruby environment: Jekyll 4.4.1, plus pages-gem for the GitHub Pages delta,
  outside Git like the existing reference clones.
- A generator that renders the case catalog and writes checksummed fixtures with
  licenses and parser-mode metadata.
- Record which commonmarker the pages-gem build resolves: 0.23.x wraps cmark-gfm,
  1.0 and later wrap comrak.
- Exit: the fixtures and the manifest are committed. Exclusions are listed, never
  counted as passes.
- Status (2026-12-24): `Tools/JekyllReference` holds locked Gemfiles for Jekyll 4.4.1 and
  pages-gem 233, the case catalog and the generator; `Scripts/ci.py --lane
  jekyll-reference --bundle-path <dir>` regenerates the fixtures in
  `Tests/LiquidJekyllTests/Fixtures` and requires them byte for byte. The pages-gem build
  resolves commonmarker 0.23.12 (cmark-gfm). See the ADR-0002 amendment for the findings.

## WP11: Jekyll tags and filters (Stage 1)

- Tags:
  - `include`, with `key=value` parameters, `include.*` and dynamic names
  - `include_relative`
  - `link` and `post_url`, through a site index the host supplies
- Filters:
  - `jsonify`, via Swift-JSON
  - `xml_escape`, `cgi_escape`, `uri_escape`
  - `slugify`, all modes
  - `normalize_whitespace`, `number_of_words`, `array_to_sentence_string`
  - `where`, `where_exp`, `find`, `find_exp`, `group_by`, `group_by_exp`, `sort`
  - `push`, `pop`, `shift`, `unshift`, `inspect`, `to_integer`
  - the four `date_to_*` filters
  - `absolute_url` and `relative_url`
- Exit: every Stage 1 fixture from WP10 passes. Divergences from Liquid 4 versus 5
  are documented as listed exclusions.

## WP12: `markdownify` and highlighting

- `markdownify` through Swift-GFM. Header IDs come from the AST, using the
  `CommonMarkGhPages` algorithm with `-N` disambiguation.
- Code blocks and `{% highlight %}` (including `linenos`) through Swift-Highlight
  tokens. They use the Rouge wrapper markup and a published mapping from
  highlight.js scopes to Rouge classes. Unknown languages fall back to plain
  `<pre><code class="language-X">`.
- Exit:
  - The cmark-gfm upstream fixtures pass through `LiquidJekyll`.
  - Header-ID cases pass.
  - Mapping tests pass.

## WP13: Jekyll documentation

- A profile guide covering:
  - what is supported, and against which reference;
  - the `markdownify` and highlighting contract (no kramdown or Rouge token identity);
  - the GitHub Pages delta;
  - how a host supplies `site`, `page`, includes and the site index.
- A DocC article in the `LiquidJekyll` catalog.
- Third-party notices for cmark-gfm, highlight.js, HighlightKit and the ported Jekyll
  behavior.

## WP14: Platform-independent integer domain (ADR-0003)

Finding from 2026-12-13: on `wasm32`, `Int` is 32 bits wide. The same is true for
watchOS on `arm64_32` devices, which watchOS 11 still supports. The platforms lane
builds only 64-bit simulators, so it cannot see this. `LiquidValue.integer(Int)`
therefore has a different value domain on those targets. The CLI showed it under
WASI: `{{ 2147483647 | plus: 1 }}` fails with "Integer overflow", while a 64-bit host
renders `2147483648`.

- Change the integer domain to `Int64` everywhere (decision D7, ADR-0003):
  - `LiquidValue.integer(Int64)`;
  - the internal runtime values (about 41 `as? Int` sites and 777 `Int` references
    in `Sources/Liquid`);
  - the ADR-0001 number rule ("exact Int64").
- Exit:
  - The same fixtures produce the same results on 64-bit hosts and under WASI.
  - Tests that assume a 64-bit `Int` use explicit `Int64`.
  - Sizes, counts, indices and limits stay `Int`, with checked narrowing.
  - The platforms lane adds an `arm64_32-apple-watchos11.0` device build.
- Status (2026-12-13): implemented.
  - The full suite passes on Linux x86_64. Debug builds check that no native `Int`
    reaches the value domain, and that check reports no site.
  - The `Liquid` library builds for WASI without patches. A scratch consumer under
    WasmKit on `wasm32` renders the boundary cases correctly (`Int32.max` + 1, the
    `Int64` bounds, dates after 2038, counters, narrowing).
  - The platforms lane builds `arm64_32-apple-watchos10.0`; it moves to 11.0 with the
    WP1 floors.
  - Open, in WP15 and WP16: the CLI and the test target do not build for WASI yet,
    so the fixtures have not run under WASI.

## WP15: WebAssembly (WASI) portability

The library and CLI were built from `cd56ca0` with the Swift 6.4.2 WASM SDK, using
temporary patches:

- The `Liquid` target needs only one fix: two date-range literals in
  `Support/DateParsing.swift` overflow a 32-bit `Int`. WP14 removes the cause.
- `LiquidCLI` needs:
  - `#elseif canImport(WASILibc)` next to `Glibc`;
  - a non-atomic write path, because WASI has no temporary files for
    `Data.write(options: .atomic)`.
- Under `wasmkit`, rendering, loops, filters, dates and `--data` produced correct
  output.
- Swift-JSON (`JSON`) and Swift-Highlight (`SwiftHighlight`) build for WASI as they
  are. Swift-GFM documents a WASI build in its own CI.
- Scope: the `Liquid` and `LiquidJekyll` libraries, and the `liquid` CLI under a WASI
  runtime. Browser hosting (JavaScriptKit) and Embedded Swift are out of scope for 4.0.
- Status (2026-12-13): implemented for `Liquid` and `liquid` (`LiquidJekyll` does not
  exist yet; WP9 to WP13).
  - `LiquidCLI` imports `WASILibc` after `Darwin` and `Glibc`. `CLIFileSafety.write` writes
    in place under `os(WASI)` and atomically everywhere else; `--output` and `--metrics`
    use it, after the existing destination validation.
  - Library, CLI and test target build for `wasm32-unknown-wasip1` in debug and release
    with `-warnings-as-errors`.
  - Under `wasmkit run --dir .`: `--version`, `render` with `--data`, `--output` and
    `--metrics`, and `validate` produce the native output, including `Int32.max + 1`
    and a date in 2040. A destination that aliases an input is still rejected.
  - Findings for WP16, from a first test run under `wasmkit`:
    - Fixture loading: `Bundle.module.url(forResource:withExtension:subdirectory:)` returns
      a path that drops the last character of the extension (`golden_liquid.jso`), so all
      fixture-backed cases (2,035) fail to load their input.
    - The default interpreter stack is exhausted in a deep render test; with
      `--stack-size 268435456` the run gets further and then traps with an out-of-bounds
      memory access in `bareBracketRequiresReceiverOnlyInStrict2`.
    - Two cancellation tests exceed their 60-second limit under the interpreter.

## WP16: WASI qualification lane

- A CI job that:
  - installs the pinned WASM SDK (with a checksum);
  - builds `Liquid`, `LiquidJekyll` and `liquid` for `wasm32-unknown-wasip1`;
  - runs the test suite under `wasmkit`.
- The test target must build without `LiquidCLI`-only Darwin/Glibc assumptions, and
  fixtures must be reachable as resources under WASI.
- Exit: the suite passes under WASI with the same counts as on Linux. Any exclusion is
  listed and reasoned. The README and PackageDiscovery then state WASI support with
  exactly that evidence.
- Status (2026-12-13): implemented; the `Swift 6.4 / WASI` CI job is required by
  `Repository correctness`.
  - `Scripts/ci.py --lane wasi` (`Scripts/check_wasi.py`) installs the SDK by checksum and
    builds `liquid` for `wasm32-unknown-wasip1` with warnings as errors. Under `wasmkit`, the
    WASI CLI must reproduce the native CLI byte for byte (version, a boundary render with
    `--data`, validate).
  - The release test suite runs under the pinned `wasmtime` 51.0.1 (SHA-256 checked,
    decision D8) and is admitted by the same inventory check as the native lanes. Locally on
    Linux x86_64: 471 tests in 101 suites passed in about 65 seconds.
  - Fixes and adaptations, each WASI-only unless stated:
    - Fixtures load through `fixtureURL(_:)`; Foundation drops the last extension
      character in `Bundle.url(forResource:…)` there.
    - Test builds link a 64 MiB wasm stack (`-z stack-size`), and `wasmtime` runs with
      `max-wasm-stack` raised: the default shadow stack overflowed silently in
      deep-nesting tests and corrupted the heap.
    - Swift 6.4.2's WASI executor blocks its only thread while a `Task.sleep` is pending, so
      a `.timeLimit` timer ran before every test body and expired. Tests use
      `.liquidTimeLimit`, which is Swift Testing's `.timeLimit` everywhere else and a no-op
      under WASI; the CI job's 60-minute timeout bounds the run.
    - `Bundle.main` needs an absolute `argv[0]` (`--argv0`), and an isolated directory is
      preopened as the guest `/tmp`.
  - Listed exclusion: `missingVolumeMetadataPreservesProvenDistinctEntries` skips its
    hard-link alias case under WASI, whose runtimes refuse hard links (EPERM). Its dangling
    symlink case uses a relative target there, because WASI forbids absolute ones. Every
    test function and case still runs, so the counts match Linux.
  - The README and PackageDiscovery state WASI support once the CI job has passed on `main`.

## Decisions (resolved 2026-12-13)

The maintainer adopted the recommendation for each open point.

| ID | Decision | Applies to |
| --- | --- | --- |
| D1 | Swift-Liquid 4.0 requires the Swift-JSON release from WP0, so that the declared platform floors match. `1.12.1` is only an interim baseline during development | WP0, WP1, WP8 |
| D2 | `Package.resolved` is committed and checked by the archive and installation lanes | WP1 |
| D3 | `--data-pointer` is optional for 4.0: it ships if WP5 has room, otherwise in 4.1 | WP5 |
| D4 | JSON contexts use a single generic context path, not one overload per existing entry point. The WP3 survey fixes the exact signature, and the public API diff justifies it | WP3, WP6 |
| D5 | Jekyll compatibility ships in 4.0 as the second library product `LiquidJekyll`, with Swift-GFM and Swift-Highlight (ADR-0002) | WP9 to WP13 |
| D6 | WebAssembly (WASI) support is qualified for 4.0 | WP15, WP16 |
| D7 | The Liquid integer value domain is `Int64` on every platform. Sizes, counts and indices stay `Int`, with checked narrowing ([ADR-0003](ADR-0003-Platform-Independent-Integer-Domain.md)) | WP2, WP14 to WP16 |
| D8 | The WASI test suite runs under a pinned, checksum-verified `wasmtime`; `wasmkit` runs the CLI comparison | WP16 |
| D9 | JSON numbers: an integer spelling must fit `Int64` exactly; a fraction or exponent becomes the nearest finite `Double` (maintainer, 2026-12-14) | WP2 |
| D10 | `LiquidJekyll` ships in 4.1, not 4.0.0; this amends D5. 4.0.0 is WP0 to WP8 and WP14 to WP16 (maintainer, 2026-12-14) | WP6 to WP13 |
| D11 | Pretty CLI JSON (`inspect`, `dependencies`, metrics files) switches to Swift-JSON's format (`"key": value`, `{}`/`[]`); content, keys and order stay; compact outputs stay byte-identical (maintainer, 2026-12-14) | WP4, WP5 |
| D12 | 4.0.0 ships from `main` including the render performance work of #68 to #70 (typed runtime values, synchronous render path), first planned for 4.1: no public declaration changes and output stays byte-identical (maintainer, 2026-12-19) | WP8 |
