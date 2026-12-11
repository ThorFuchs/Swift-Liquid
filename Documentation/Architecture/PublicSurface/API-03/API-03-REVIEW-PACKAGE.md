# API-03 standalone review package

This package is a proposed design for ratification; no production implementation, parser qualification or release is implied.

# API-03 decision package — proposed for ratification

## Evidence and scope

Published 2.0.0 source `390016a96a64a558bdc7844a0a456bf601156307` / `6c78358181e62aced96109870e2f09b11ed1be01`; development candidate `f649c43f9897a360fa484a7bbc3fc1c979f21649` / `889f3cb6a6611d3821038dbbc94f6f66c01f7775`. API-01 commit `b034db0628be2bd81e3688cf857d11630f2b7dc0`, tree `449c22feea3253ff6bd6bfecc90baca216111a32`, manifest `055fcc39f35a99ca5c2e90a1e89be059b8fecf4aeba957ede6727ef9f3092afb` (274 entries). API-02 commit `e5f9b11b910fe5e6e2abebddf5976162d5af7e6e`, tree `a1e2e211eb4bdf4d54c28775671d3a7660d3faf2`, manifest `957b0908179d59dac998dd45a56413486e73ef4a92c2bcc6ccb91595f36809ec` (23 entries). Both manifests were verified. API-02 is a descendant design snapshot; no divergent production baseline was merged.

The compiler graphs have 382 development identities, 332 published identities with matching compiler-rendered signatures, and 50 development-only symbol identities across 7 structs, 3 enums, 9 cases, 17 initializers, 7 properties, 5 methods and 2 operator members; 3 are synthesized. They are not 50 independent APIs. A representative consumer type-checks against both and six runtime observations match. The existing 80-call matrix has 26 type-checks and 54 rejections; many rejects represent invalid/unsupported call shapes, not missing capabilities. The CLI has 60 passing regression cases and 26 extra probes. The callback runtime helper required macOS 15, which does not establish macOS 14 execution.

## Proposed decisions

1. Retain simple raw and parsed render methods and `LiquidTemplate`. Add `engine.compile` as a forwarding convenience with engine limits and explicit mode/profile. No second representation.
2. Add one parsed-root `renderReport` with `LiquidReportOptions`, exclusive typed composition, explicit fail/recover and optional metrics. Preserve existing compatibility methods and error identities. New-report known terminal failures use structured `LiquidOperationFailure`; cancellation and foreign errors remain unchanged.
3. Preserve lazy selected-source parsing, parsed dictionaries and exact-registry eager preparation as separate cases. Exact registry + ordinary hosts rejects before callbacks; host+lazy throwing and host+metrics require implementation, not presumed support. Closed-system remains separate.
4. Adopt six stable library diagnostic codes and four phases, optional verified root/partial source extent, typed resources and no synthetic provenance. CLI has its own input/argument/output codes but uses library codes for engine errors. Recovered error diagnostics never imply an error-free render.
5. Preserve published declarations and useful overloads as compatibility paths. CLI intentionally changes stdin conflict preflight, destination alias rejection and selected nonzero status values; these need migration guidance and exact-script tests. Complete 2.x behavioral compatibility remains an implementation/release gate, not a condition for choosing an architecture.
6. Retain a dependency-free package and typed CLI model. Canonical inspection is `inspect template` / `inspect dependencies`; `analyze` stays a compatibility route. Reconsider an external parser only after measured maintenance/feature inadequacy and separate approval.
7. Reject dual stdin before reads and protected destination aliases before render/write; check normalized/resolved paths and file identity, revalidate at delivery, and explicitly limit guarantees under concurrent mutation. Preserve atomic completed-output replacement and nontransactional auxiliary writes.
8. Adopt proposed exits 0 success, 2 usage, 3 input, 4 syntax, 5 render, 6 limit, 7 output, 8 observed cancellation and 70 internal; actual signals remain OS signal events. Preserve dependency findings as success. Machine diagnostics are one bounded schema-1 stderr document when selected.
9. Initial scope excludes config files, reference-time CLI flag, recover/fail-on-finding CLI, shell completion generation, man pages, prepared registry, Encodable bridge, custom tags and Jekyll. Keep current engine reference-time property and SwiftPM source installation. Use a release-injected version identity without runtime Git/network.

The exact proposed declarations, option matrix, source/diagnostic contracts, failure precedence and implementation obligations are specified by `PUBLIC-SURFACE-3.0.md`, `PUBLIC-API-SIGNATURES.swift.txt` and `DIAGNOSTICS-AND-CLI-CONTRACT.md`. None is shipping behavior until separately authorized and qualified.


---

# Swift-Liquid 3.0 public surface — proposed normative contract

**Status: proposed for Control Tower ratification; no production implementation is implied.** `PUBLIC-API-SIGNATURES.swift.txt` is the canonical proposed Swift declaration set; where it adds types or methods, those declarations are compile-only prototypes today. Existing public declarations not replaced below remain available with their established semantics. Implementation and release qualification are separate gates.

## Swift core and lifecycle

Keep `LiquidEngine().render(template:context:) async throws -> String` and `render(_:context:)` with their existing defaults and errors. Keep immutable checked-Sendable `LiquidEngine`, `LiquidTemplate`, typed `LiquidValue`, ordered `LiquidObject`, and explicit engine-scoped filters. Preserve exact Unicode scalar spelling for object keys, insertion order, duplicate-key replacement position, the native integer/finite floating-point domain and missing versus explicit null. No implicit `Any`, reflection or application-model traversal.

Add only `engine.compile(_:syntaxMode:extensionProfile:) -> LiquidTemplate` as specified in the signature file. It forwards to the existing `LiquidTemplate` constructor with that engine's `limits`; it creates no second representation. The template retains original source bytes, syntax mode and extension profile. Concurrent render tasks share immutable values, each with its own mutable state and work budget. Reuse across compatible engines does not skip existing source/depth and profile checks at the executing operation. Existing error precedence remains per compatibility route. A root carrying `.closedSystemV1` is rejected by ordinary standard `renderReport`; use the separate explicit system API. Parsed templates do not retain callbacks or engines.

## Advanced execution

`renderReport(_:context:options:)` accepts a parsed root and returns complete output, ordered diagnostics and optional successful metrics. `LiquidComposition` is exactly one of no partials, parsed dictionary, lazy source dictionary with optional resolver, or eager exact registry. `.fail` throws at the first known Liquid failure; `.recover` returns eligible errors and established mode-specific error text. Known terminal Liquid/configuration failures become `LiquidOperationFailure` only in this new method. `CancellationError` and unexpected foreign errors propagate unchanged. No terminal failure publishes output, diagnostics or metrics. Existing `render`, located, diagnostic and measured APIs remain compatibility paths; no claimed implementation change occurs before approval.

No-partial and parsed-dictionary routes allow ordinary host roots, both policies and metrics. Lazy sources allow ordinary host roots and both policies; metrics and throwing+host lazy combinations require implementation. Exact registry supports both policies and metrics without host roots; exact registry plus ordinary host roots rejects deterministically before callbacks. The closed-system environment remains its separate current path; report integration is deferred. This is not a Cartesian product promise; see `CAPABILITY-MATRIX.json`.

The lazy route admits source capacities but parses a partial on selection; an invalid unused partial remains unparsed. Exact-registry preparation admits and prepares all entries before callbacks, including unused entries; its associated syntax mode (default lax) applies to raw entries independently of the parsed root. Lazy source partials use the parsed root mode. Parsed entries preserve their own syntax/profile and are revalidated where current paths require it. Name resolver selection is limited to explicitly admitted source entries. Exact names use exact UTF-8 bytes followed only by literal `.liquid` suffix fallback. Legacy dictionary identity and existing resolution remain unchanged. No global cache, implicit filesystem or network access. A prepared registry is deferred.

## Diagnostics, resources and profiles

The signatures define `LiquidIssue`, stable code/phase, optional verified original-source identity and extent, and typed resource identity. The precise codes, source-coordinate semantics, privacy, CLI encoding and exit mapping are in `DIAGNOSTICS-AND-CLI-CONTRACT.md`. No source spans, parser internals or opaque continuations are public.

Keep current `LiquidLimits` defaults, validation, invocation ownership, registry and dependency limit ownership. Preserve the existing `nestingDepth`/`renderingDepth` coupling and their distinct runtime limits; changing either is a separately approved migration. Do not promise internal `32*n+4096` accounting as public API. Logical work and capacity are not wall-clock, process-memory or callback sandbox guarantees. The current engine `referenceTime` is fixed per engine when supplied; omitted time is selected by existing rendering behavior. An invocation clock override is deferred. Cancellation is cooperative with a final checkpoint; a request after that checkpoint may race with return.

Standard Liquid grammar, explicit filters, host capabilities, `.closedSystemV1` and application integration are distinct. Standard names remain protected; the closed system profile is opt-in and not an HTML safety certificate. Generic custom tags, Jekyll, unrestricted model bridges, implicit caching, `Encodable` bridging and arbitrary new host capabilities are deferred.

## CLI commands and option set

| Command | Accepted option families |
|---|---|
| `liquid render TEMPLATE` | `--data PATH`, `--partials DIR`, `--output PATH`, `--metrics PATH`, `--syntax-mode MODE`, `--strict-filters`, `--diagnostics text|json` |
| `liquid validate TEMPLATE` | `--syntax-mode MODE`, `--diagnostics text|json` |
| `liquid inspect template TEMPLATE` | `--syntax-mode MODE`, `--format text|json`, `--diagnostics text|json` |
| `liquid inspect dependencies TEMPLATE` | `--syntax-mode MODE`, `--format text|json`, `--partials DIR`, `--diagnostics text|json` |
| `liquid analyze TEMPLATE` | Preserve existing forms and schema-1 output, forwarding to the same template/dependency operation. |
| `liquid --help`, `liquid --version` | Root help/version; command help is generated from the same internal definitions. |

Recognize `--` to terminate options, except stdin `-` remains a valid positional input. Every value option appears at most once; required arguments must be present. Syntax modes are `lax`, `strict`, `strict2`; default lax. Inspection format defaults to text, diagnostics to text, strict filters off. Validate parses the root only and does not prove render success. Missing/dynamic dependencies and cycles remain findings with exit 0. Existing schema-1 inspection, dependency and metrics meanings remain unchanged.

Choose the dependency-free typed internal command model. Reconsider ArgumentParser only if measured maintenance burden, completion/manual generation defects or command complexity cannot be addressed within the current model, after measuring dependency resolution, platform support, binary size and acquisition costs and receiving a separate dependency decision. The package remains dependency-free for this proposal.

At most one input role may consume stdin; reject conflicting roles before reading. Reject output/metrics destinations that alias inputs, discovered partials or one another by normalized/resolved path and existing filesystem identity, including relative paths, symlinks and hardlinks. Preflight after explicit input discovery and before rendering; revalidate before delivery. No implicit in-place rendering. Race protection against concurrent filesystem mutation requires platform-specific open/identity guarantees and remains bounded by them. Successful output-file replacement is atomic after complete render; stdout is not atomic. Metrics is an independent write after output, so a later metrics failure may accompany delivered output.

CLI filesystem discovery remains explicit, recursive, `.liquid` only, hidden entries and symbolic links skipped, root containment checked before read, errors surfaced, and byte/name/count limits enforced. Existing `analyze` and render dictionary identity remain compatibility paths. A single exact-registry filesystem mode is deferred until collision, order and name-identity migration are explicitly approved; do not silently unify current loaders. Existing metrics schema 1 excludes CLI read/parse time and has null parse duration for parsed calls.

CLI diagnostics, exit codes and deterministic stage precedence are normative in `DIAGNOSTICS-AND-CLI-CONTRACT.md`; proposed JSON schema is `CLI-DIAGNOSTICS-SCHEMA.json`. No auto config, explicit config file, reference-time flag, fail-on-findings, recovery CLI, completion generator, man pages or new binary distribution is in initial 3.0 scope. Retain SwiftPM source installation. Generate `--version` from one release-controlled source at build time without runtime Git or network; report an explicit development identity when no release value is injected. Exact build injection and release verification are implementation obligations.

## Compatibility and gates

Preserve published 2.x declarations and analyze routes as conveniences or forwarding APIs; the proposal changes CLI stdin conflicts, output alias acceptance, certain nonzero status values and explicitly selected machine diagnostics. It introduces new APIs without removing old ones. `COMPATIBILITY-MATRIX.json` maps 382 compiler identities to grouped qualification contracts; signature matches are not behavioral proof. The 50 candidate-only identities include types, members, overloads and synthesized members, not 50 independent capabilities. Grouped implementation tests must establish source compatibility, error/default/limits behavior and no protected side effects. User authorization is required before implementation, package dependency changes, public source transfer, merge or release.


---

# Canonical proposed Swift signatures

```swift
// API-03 normative proposal: design and type-check model only, NOT implemented.
import Liquid

public enum LiquidComposition: Sendable {
    case none
    case parsed([String: LiquidTemplate])
    case lazySources([String: String], resolver: LiquidTemplateNameResolver?)
    case exactRegistry(LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax)
}
public enum LiquidExecutionPolicy: Sendable { case fail, recover }
public struct LiquidReportOptions: Sendable {
    public let composition: LiquidComposition
    public let hostObjects: [LiquidHostObject]
    public let policy: LiquidExecutionPolicy
    public let collectMetrics: Bool
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false) {
        self.composition = composition; self.hostObjects = hostObjects
        self.policy = policy; self.collectMetrics = collectMetrics
    }
}
public enum LiquidDiagnosticCode: String, Sendable {
    case syntax = "liquid.syntax"
    case runtime = "liquid.runtime"
    case invalidValue = "liquid.invalid_value"
    case invalidConfiguration = "liquid.invalid_configuration"
    case limitExceeded = "liquid.limit_exceeded"
    case recoverableHost = "liquid.recoverable_host"
}
public enum LiquidOperationPhase: String, Sendable {
    case admission, compilation, rendering, inspection
}
public enum LiquidSourceExtent: Sendable {
    case exact(startUTF8: Int, endUTF8: Int)
    case containing(startUTF8: Int, endUTF8: Int)
    case point(utf8Offset: Int)
    case unavailable
}
public enum LiquidSourceID: Sendable { case root, partial(String) }
public struct LiquidSourceLocation: Sendable {
    public let sourceID: LiquidSourceID
    public let extent: LiquidSourceExtent
    public let line: Int?
    public let column: Int?
}
public enum LiquidResource: Sendable {
    case sourceBytes, outputBytes, loopIterations, nestingDepth, renderingDepth
    case renderSteps, contextValues
    case registryEntries, registryNameBytes, registryNameLength
    case dependencyTemplates, dependencyNameBytes
    case other(String)
}
public struct LiquidIssue: Sendable {
    public let code: LiquidDiagnosticCode
    public let phase: LiquidOperationPhase
    public let message: String
    public let source: LiquidSourceLocation?
    public let resource: LiquidResource?
}
public struct LiquidOperationFailure: Error, Sendable {
    public let issue: LiquidIssue
}
public struct LiquidRenderReport: Sendable {
    public let output: String
    public let diagnostics: [LiquidIssue]
    public let metrics: LiquidRenderMetrics?
    public var hasErrors: Bool { !diagnostics.isEmpty }
}
extension LiquidEngine {
    // These bodies are traps solely to allow type-checking the proposed signatures.
    public func compile(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                        extensionProfile: LiquidExtensionProfile = .standard) throws -> LiquidTemplate {
        fatalError("API-03 compile-only prototype")
    }
    public func renderReport(_ template: LiquidTemplate,
                             context: LiquidObject = [:],
                             options: LiquidReportOptions = .init()) async throws -> LiquidRenderReport {
        fatalError("API-03 compile-only prototype")
    }
}


```

---

# API-03 diagnostic and CLI contract — proposed

## Diagnostic vocabulary

`LiquidIssue` is the proposed library diagnostic; all six codes are stable identifiers, independent of message wording: `liquid.syntax`, `liquid.runtime`, `liquid.invalid_value`, `liquid.invalid_configuration`, `liquid.limit_exceeded`, and `liquid.recoverable_host`. Phases are `admission`, `compilation`, `rendering`, `inspection`. The issue carries a human message, optional verified location and optional typed resource identity. These cases distinguish existing error families; they do not convert arbitrary Swift errors into Liquid issues. Existing convenience methods preserve their existing errors; the new report method throws `LiquidOperationFailure` for known terminal Liquid/configuration failures, rethrows foreign errors unchanged, and propagates `CancellationError` unchanged. `.recover` returns ordered eligible diagnostics and the established mode-specific error text. A nonempty diagnostic list means the render contains recovered errors. Terminal failure returns no report or metrics.

Source identity is `.root` or `.partial(String)`; partial names compare by their exact UTF-8 bytes, not Swift canonical-equivalence, and identity is scoped to the invocation's explicit input. No implicit path is created. `exact(startUTF8:endUTF8:)` and `containing` are valid scalar-boundary, half-open original-byte spans; `point` is a verified original byte offset, and `unavailable` declares no extent. Optional line and column are one-based, LF-counted and Unicode-scalar-based; CR is an ordinary scalar and CRLF advances at LF. An exact span is used only when the offending range itself is known; otherwise use containing/point or unavailable. Invalid or synthetic provenance is never represented as exact. The CLI may attach the explicit input path as presentation metadata without changing source identity.

Typed resource identities appear in the proposed signatures; `.other(String)` retains currently exposed future or specialized named limits without claiming a public parse-work formula. `LiquidError.syntax`, `.rendering`, `.invalidValue` and `.limitExceeded` map respectively to `liquid.syntax`, `liquid.runtime`, `liquid.invalid_value` and `liquid.limit_exceeded`. Registry invalid limits or duplicate names map to `liquid.invalid_configuration`; registry capacity failures map to `liquid.limit_exceeded` with the corresponding registry resource. Explicitly recoverable filter/host failures map to `liquid.recoverable_host` when recovered. JSON input errors remain `LiquidJSONError` in existing APIs and become CLI input errors when processing CLI data. `LiquidSystemError` remains unchanged on the separate closed-system path; incompatible profiles in the new report path map to `liquid.invalid_configuration`. A resource is included only when its identity is established: the existing `nestingDepth` error does not by itself prove whether syntax/value depth or active rendering depth was exhausted. Neither a source location nor the message automatically adds source text, context or callback arguments. Existing foreign errors may contain sensitive text; presentation must not assert those messages are sanitized.

## CLI diagnostic stream

With `--diagnostics json`, emit exactly one UTF-8 `liquid.diagnostics` schema-1 JSON document plus newline on stderr, never mixed with human prose; render output remains stdout or the selected output file. All diagnostics are ordered by encounter, severity is `error`, source is omitted when identity itself cannot be established, and optional coordinates are omitted when not established. Unknown fields are allowed within a schema version; consumers reject unknown schema versions. Full source and context are not automatically included. The document is bounded to 65,536 UTF-8 bytes: use bounded code/message/location entries and, if the full document cannot fit, emit one `cli.diagnostics_overflow` diagnostic; retain the original failure's exit category. JSON escaping, valid UTF-8 and limits are measured after encoding. This bound is a CLI presentation budget, not an engine quota. The CLI must pre-reserve enough space for its fixed overflow document.

Engine codes retain the same meaning on CLI. CLI-owned stable codes are `cli.usage.invalid`, `cli.usage.stdin_conflict`, `cli.usage.destination_alias`, `cli.input.invalid`, `cli.output.failed`, `cli.cancelled`, `cli.internal`, and `cli.diagnostics_overflow`; phases `arguments`, `input`, `output` describe CLI work. This is adapter vocabulary, not a second Liquid engine taxonomy. Syntax, render, limits, and engine invalid values use the library codes. Cancellation retains `CancellationError` inside Swift; the CLI maps observed cancellation to its process category without converting the original Swift error.

Select JSON early only when raw arguments contain exactly one unambiguous `--diagnostics json` pair before `--`; otherwise parser errors use text. A valid explicit `--diagnostics text` uses text. Malformed, duplicate or contradictory diagnostics selectors use text and exit 2 because no unique machine stream was selected. This bounded pre-scan performs no input reads, filesystem access or template execution. Unknown extra JSON fields are permitted; changes to required fields, code meaning or source-coordinate semantics require a new schema version.

## Exit statuses and precedence

| Exit | Category |
|---:|---|
| 0 | success, including dependency findings |
| 2 | invalid invocation, conflicting stdin or destination alias |
| 3 | input or encoding error, invalid context/configuration data |
| 4 | Liquid syntax failure |
| 5 | Liquid runtime failure |
| 6 | resource exhaustion |
| 7 | output or auxiliary filesystem failure |
| 8 | application-observed cancellation |
| 70 | internal/unexpected software failure |

An engine `liquid.invalid_configuration` discovered during command construction or option validation exits 2; invalid admitted data exits 3. Registry and other input admission limits exit 6 when they are capacity exhaustion; invalid registry configuration exits 2. A signal-terminated process is reported by the OS as a signal, not fabricated as normal exit 8 or 130. Existing scripts that check exact exit 1 need migration. Recovering render returns 0 if complete even with recovered diagnostics; the JSON/text report explicitly exposes errors. This initial CLI does not offer recovering render or fail-on-finding flags; they are deferred until implemented and separately specified. Missing/dynamic references and cycles remain successful findings.

Order is: parse and validate command/options and stdin ownership; validate explicit input/output roles and discover protected inputs; read/admit inputs within limits; parse/inspect/render; perform final output checks and deliver complete output; then write independent metrics/diagnostics sidecars where configured. Once an operation fails, later stages do not run; a cancellation or foreign failure already observed is not replaced by a later validation. Overlap between alias and input-read errors is resolved by stage order, then by command argument order within a stage; filesystem race outcomes may vary. Preflight and delivery revalidation reduce alias risks but do not claim atomic protection against concurrent filesystem mutation.


---

# Implementation roadmap — proposed

| Increment | Work | Dependency and acceptance evidence |
|---|---|---|
| API-I01 | `compile`, typed composition/report, compatibility forwarders, explicit rejection and admission ordering. | Independently developable against current parser, but final source/location and Q1 integration must reconcile; grouped source/behavior/mode/limits/callback tests, 2.x consumers and 80-call transition matrix. |
| API-I02 | Stable diagnostic vocabulary, failure conversion and source projection. | Requires SOEP production source-provenance integration for new exact ranges; no fabricated locations; cancellation and foreign-error/CLI tests. |
| CLI-I01 | Typed command model, aliases, stdin ownership, safe destinations and structured diagnostics/exits. | Can start independently using existing library; final stable error mapping depends on API-I02; filesystem symlink/hardlink/race, old schema and signal tests. |
| DX-I01 | Public consumer documentation, command-specific help, version provenance and migration. | Can draft independently; executable examples depend on API-I01/CLI-I01. Completion/manual/binary distribution are deferred. |
| Grammar completion | Finish standard tag and mode grammar under the separate SOEP plan. | Requires final grammar integration; this design does not certify it. |
| Release qualification | Conformance, all supported platforms, sanitizer and performance, CLI schemas and delivery. | Requires complete Q1/parser and cross-platform gates; no waiver or release authorization. |

Evidence for API-01/API-02 remains immutable. No increment may modify the frozen Q1 candidate in place, reset a budget, weaken sandbox security or invent source provenance.


---

# API-03 targeted feasibility

- Compiler: Apple Swift 6.4.2 (swiftlang-6.4.2.1.9), Swift language mode 6, macOS ARM64.
- Module: candidate `f649c43f9897a360fa484a7bbc3fc1c979f21649`, tree `889f3cb6a6611d3821038dbbc94f6f66c01f7775`, built during the retained API-01 extraction.
- Command: `xcrun swiftc -swift-version 6 -typecheck -I /private/tmp/api01-current-build/out/Products/Debug prototypes/Signatures.swift prototypes/Consumer.swift`.
- Result: exit 0 (`typecheck.exit`, `typecheck.log`). The prototype declarations use `fatalError` stubs and were never executed; this establishes type-checking only. It does not establish evaluator support, error mapping, cancellation, source provenance or runtime compatibility.
- Preserved predecessor evidence: API-01's existing dual-version consumer type-check and six matching runtime observations; 80 call shapes (26 accepted, 54 rejected); runtime callback witness limited to macOS 15 by its synchronization helper. API-02's 60 CLI checks and 26 behavior observations are separate historical receipts.
- Proposed CLI fixtures are expectations only, not results from an implemented command. Historical dual-stdin and alias observations remain unchanged in API-02 evidence.

