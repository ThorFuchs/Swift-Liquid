# ADR 0003: A platform-independent 64-bit integer domain

- Status: accepted by the maintainer on 2026-12-13; implementation targets 4.0.0
- Amends: [ADR 0001](ADR-0001-Swift-JSON-Core-Dependency.md), decision 4. "Exactly
  representable as `Int`" becomes "exactly representable as `Int64`".
- Work packages: WP14 to WP16 in
  [Swift-Liquid-4.0-Work-Packages.md](Swift-Liquid-4.0-Work-Packages.md)

## Context

Swift-Liquid 3.0 stores Liquid integers as Swift `Int`, for example in
`LiquidValue.integer(Int)`, in the runtime values and in the number literals the
parser accepts. `Int` follows the target's pointer width:

- It is 64 bits on macOS, iOS, tvOS, visionOS, Linux and the watchOS simulator.
- It is 32 bits on `wasm32` (WASI) and on watchOS `arm64_32` devices, which
  watchOS 11 still supports.

A trial build on 2026-12-13 with the Swift 6.4.2 WASM SDK made the difference visible:

- `Support/DateParsing.swift` does not compile, because its year-range constants
  overflow a 32-bit `Int`.
- After a local fix, the CLI under `wasmkit` renders `{{ 2147483647 | plus: 1 }}` as an
  "Integer overflow" error. A 64-bit host renders `2147483648`.
- The test target does not compile, because tests use 64-bit literals.

The platforms lane builds only 64-bit simulators, so it cannot detect any of this. The
same template and context can therefore produce different results on supported
platforms. The ADR 0001 number rule would also accept different JSON numbers depending
on the target.

## Decision

1. The Liquid integer value domain is `Int64` on every platform. This covers:
   - `LiquidValue.integer(Int64)`;
   - the runtime's internal integer values, arithmetic, ranges, comparisons and
     integer filter arguments;
   - integer literals in templates;
   - the date arithmetic in seconds;
   - JSON conversion under ADR 0001: a number converts to an integer only when it is
     exactly representable as `Int64`.
2. Overflow behavior stays as specified in 3.0: an explicit error, never wrap-around.
   The `Int64` bounds now apply on every platform.
3. Sizes, counts, indices and resource limits (`LiquidLimits`, byte counts, loop
   indices into Swift collections) stay native `Int`. Their defaults and documented
   maxima must fit in 32 bits. A limit above `Int32.max` is a configuration error on a
   32-bit target, never a silent truncation.
4. Every conversion between the value domain and a native `Int` is checked, in both
   directions. Narrowing an `Int64` to an `Int` index on a 32-bit target throws the
   same error as an out-of-range index.
5. This breaks the public API (`LiquidValue.integer`, and any public signature that
   carries a Liquid integer). It ships in 4.0.0, the only possible window before 5.0.

## Consequences

- WP14 migrates the core:
  - about 41 `as? Int` sites and 777 `Int` references in `Sources/Liquid`, each
    classified as either a value (moves to `Int64`) or a size or index (stays `Int`);
  - tests that assume a 64-bit `Int` use explicit `Int64`.
- The platforms lane adds a device build for `arm64_32-apple-watchos11.0` next to the
  simulators. The WASI lane (WP16) builds for `wasm32-unknown-wasip1` and runs the
  suite under `wasmkit`. Together they cover both 32-bit targets.
- Evidence for 4.0:
  - The same fixture results on a 64-bit host and under WASI.
  - Boundary cases at `Int32.max`, `Int32.max + 1`, `Int64.max` and `Int64.min`,
    including arithmetic overflow, ranges, `slice` and `truncate` arguments, and date
    seconds.
  - Narrowing tests for indices on 32-bit targets.
- The migration guide documents the `LiquidValue.integer` type change. For most callers
  on 64-bit platforms, `Int(value)` or `Int64(value)` at the boundary is the only change.
- `LiquidJekyll`'s `to_integer` and number filters use the same domain.
