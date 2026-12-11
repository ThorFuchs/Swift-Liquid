# SOEP-P0 primitive measurement policy

These are standalone primitive microbenchmarks, not parser qualification. Use
Swift 6.4 in language mode 6 with `-O` on macOS ARM64 and Linux ARM64. Preserve
exact source, compiler/SDK identities, output checksums and individual process
records. Use the retained SP02/SP03 clocked/unclocked historical calibration
probe before the population. Sample compiler activity before and during the
population and retain invalid attempts; do not time while compilers are active.

Each scenario uses seven fresh processes per implementation with cyclically
rotated order. A median absolute deviation greater than 15% triggers a second
seven-process rotated population for that scenario, without changing
thresholds. Every executable validates its own result before and after timing,
and the driver checks equal checksums for implementations with the same
semantics. Peak RSS is process high-water memory, not an allocation count.
Capacity changes are a separate functional observation, not allocation counts.

Event append/mutation/borrowed traversal and destruction use small (16) and
large (8,192) records, with growth and pre-reservation separately measured.
Block push/current-frame mutation/nested attachment/pop/destruction use the
same counts in conventional copyable Array and UniqueArray of noncopyable
frames. Scalar versus InlineArray marker classification uses the same byte
population. Source view acquisition/count and traversal are separate scenarios;
materialization is explicitly timed only in `source-materialized`, while
`source-span` uses a prebuilt Array. String shapes include short, native ASCII,
multibyte, combining and NSString-bridged inputs. Compare checksums only within
matching workloads and shapes. Runtime output reports whether the scoped
contiguous view was returned; this is not a zero-allocation observation.

The AST probe compiles the baseline's actual internal AST into the standalone
same-module executable. It compares direct native Array accumulation with
UniqueArray accumulation followed by explicit conversion, and independently
exercises bounded nested construction/traversal/destruction. Deep destruction
is included in whole-call timing and is not isolated as a separate duration.
No workload changes release thresholds, implies a parser speedup, or proves a
universal allocation, complexity or latency bound.
