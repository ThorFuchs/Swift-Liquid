# CLI 3.0 RFC — draft

**Status: PARTIAL; not ratified, not implemented.** The API-01 draft has not been shown ratified. CLI diagnostics, source identity, recovery and advanced composition depend on its eventual decisions.

## Commands and parsing

Recommend `render`, `validate`, `inspect template`, `inspect dependencies`, plus compatibility `analyze` forwarding to the same library operations. Require explicit `template` or `dependencies` after `inspect`; never interpret a positional filename as an implicit subcommand. Preserve existing `analyze` flags and schema-1 output. Preserve root `--help` and `--version`; add command-specific help, explicit error policy and a literal `--` terminator only as separately qualified changes.

Recommend a small typed internal command model in the existing dependency-free package. It avoids changing the root dependency graph, but generated completion/man pages and exhaustive validation become project maintenance obligations. Official [Swift ArgumentParser](https://github.com/apple/swift-argument-parser) provides typed/async commands, generated help and completion; [its changelog](https://github.com/apple/swift-argument-parser/blob/main/CHANGELOG.md) documents manual-page tooling and version-dependent Swift requirements. A CLI-only target dependency still enters the [SwiftPM package dependency graph](https://docs.swift.org/swiftpm/documentation/packagemanagerdocs/addingdependencies/), affecting resolution. No binary-size, install, floor or performance comparison was executed. Revisit a separate CLI package only if measured distribution benefits justify fragmentation; no package adoption is authorized.

## Options, configuration and execution

Retain current spellings where semantics remain unchanged. Candidate options `--diagnostics`, `--reference-time` and explicit versioned JSON configuration require dedicated implementation decisions and API-01 contracts. Recommend no ambient search or environment overrides. Explicit configuration may only supply understood library limit fields; CLI flags override a config field only when explicitly supplied. Paths in config resolve relative to the config file, CLI paths relative to working directory; this is a proposal, not current behavior. Reject duplicate or unknown keys and unsupported versions; bound configuration bytes before decoding. Exact schema, valid numeric domain and validation/error precedence remain open, so no normative configuration schema is issued.

Render output goes to stdout or an explicit atomic output file. A proposed 3.0 preflight rejects input/output aliases, including hard links and resolved path aliases, before overwriting. The current CLI allows output to replace its template. Proposed stdin ownership rejects template `-` and `--data -` together before reading; current behavior consumes stdin twice and fails parsing the second use. These are compatibility changes needing ratification.

Metrics remain opt-in schema 1 with the current timing boundary: CLI input reading and parsing are outside the measured parsed-template call; parse duration is null. The metrics write follows output delivery and is not one transaction with output. An auxiliary-write failure may occur after output has reached stdout or the output file.

## Diagnostics and process outcomes

Current CLI emits `liquid: …` on stderr and exits 1 on caught errors. A candidate JSON diagnostics document would be emitted as one UTF-8 JSON object on stderr when explicitly requested, separately from rendered stdout. Stable codes, source identity, phase, limit identifiers, recovered diagnostics, redaction and `CancellationError` mapping depend on API-01 ratification. Argument failures before diagnostic-mode selection remain an open parser design issue. No final schema or exit-code assignment is adopted here.

Validation proves root parsing under the selected mode and default limits; it does not prove partial validity, reference resolution or successful rendering. `analyze --dependencies` exposes missing/dynamic references and cycles as successful findings. Inspection is non-executing; syntactic reads are not required-input schemas.

## Delivery

Keep SwiftPM source builds and existing published installation routes. No binary distribution, Linux runtime qualification, package-manager publication, completion script or manual page is claimed. Recommend completion generation for Bash, Zsh and Fish from the same declarative command description, with no template execution or network; generated help/manual pages need consistency checks. A release-generated version constant and optional build provenance should work without Git or network at runtime, but source of release version and verification require a separate release decision.
