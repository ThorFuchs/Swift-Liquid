# API-01: Draft Swift public surface for 3.0

Status: **design draft; not ratified or implemented**. Authority is split between published 2.0.0 (`390016a96a64a558bdc7844a0a456bf601156307`), the source candidate `f649c43f9897a360fa484a7bbc3fc1c979f21649`, and these proposals. The experimental parser is not a public feature.

## Primary experience

Keep `LiquidEngine().render(template:context:) -> String` and `LiquidTemplate` construction plus parsed rendering. Engines and parsed templates are immutable checked-Sendable values; render state is invocation-owned. A parsed template retains original source, syntax mode and extension profile. Its existing AST remains internal. Callers may share a template across tasks; each engine must admit its source and relevant structural capacities at use. Profile compatibility and lower limits are checked under the exact execution route; do not promise a uniform failure precedence until the overloads are audited.

At scale, the application owns template and registry lifetimes and concurrency. Parsing a root once avoids reparsing it, but current exact-registry rendering still admits every entry and prepares raw entries on every invocation. An immutable prepared registry is a potential later optimization only after a separate resource, identity, lifetime and failure-precedence design; there is no implicit global cache. `engine.compile` is deferred until a concrete configuration-ownership benefit is demonstrated.

## Advanced render direction

Prefer one explicit invocation request with a typed composition choice, recovery choice and optional measurement. Keep context and capability bindings invocation-owned; engine filters and engine limits remain immutable engine configuration. An advanced report should hold output, diagnostics and optional metrics, with an explicit indication of recovered errors. A throwing operation produces no success report after cancellation, quota, syntax, unexpected host, or admission failure. The exact declarations and error mapping remain open. No adapter may bypass the existing evaluator or admission path.

A composition enum must distinguish dictionary inputs, lazy source/resolver inputs and exact registries. It must not silently prepare unused lazy entries, delay eager registry validation, change name identity, or combine a resident system environment with ordinary host roots without an authorized implementation. The current matrix describes available overloads; unsupported combinations are not promises.

## Data, execution, extensions

`LiquidValue` and ordered `LiquidObject` remain authoritative. Exact Unicode scalar spelling, first-position replacement for duplicate keys, native-width integers, finite Double admission and null-versus-missing are preserved. Prefer explicit application conversion. An Encodable bridge is deferred pending ordering, date, integer overflow, custom encoder, resource and cancellation contracts; no `Any` or reflection bridge.

Filters remain explicitly registered immutable engine configuration with `@Sendable` callbacks and reserved-name protection. Host objects expose only registered capabilities, with indexers, finite sequences, special boxed values and partial binding treated as explicit specialized integrations. Preserve recovery of designated host failures and propagation of foreign errors.

Retain current limit ownership and defaults pending individual review, especially the `nestingDepth` setter coupling to `renderingDepth` and their distinct limits. Cancellation remains cooperative and `CancellationError` remains cancellation. An explicit reference time belongs to engine configuration today. Any invocation override needs its own precedence and concurrent reuse contract. Logical quotas do not bound process memory, wall time or trusted callback behavior.

Standard Liquid, application filters, host capabilities, versioned specialized profiles and external integrations are separate. `closedSystemV1` is explicit and is not an HTML safety certificate. Future Jekyll belongs in a companion layer; E2's proposed typed grammar seam requires parser ownership, source spans, scoped execution, name protection, budgets and cancellation, and no raw AST or unrestricted parser callbacks.

## Required decisions before ratification

The API census still needs declaration-by-declaration semantics, availability and migration classification. Requested capability combinations need compile-negative and executable admission tests. Structured diagnostic codes, range precision, error mapping and an advanced request signature need an approved design. A proposed 3.0 prototype and full ten-journey acceptance matrix remain outstanding. See `API-01-RETURN.md` and `API-DECISIONS.md`.
