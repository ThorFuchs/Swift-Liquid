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
