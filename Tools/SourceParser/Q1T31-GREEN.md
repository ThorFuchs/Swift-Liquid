# Q1-T31 focused sanitizer GREEN

RED predecessor: `80d30c3dc2cc10e83f6aed408d80b8c3129b063f`.

The focused correction is confined to the experimental source parser under
`Tools/SourceParser`. It factors the `primary` dispatcher branches into small
leaf methods, reducing unoptimized recursive dispatcher frame size. Parsing
order, source ownership, work charges, limits, and AST construction are
unchanged. No file under `Sources/Liquid`, public API, fixture, package pin, or
dependency changes.

On macOS ARM64 with Apple Swift 6.4.2, Swift language mode 6, and `-Onone`, the
retained full expression-resource profile passes ASan at depths 40, 41, and
42, and TSan at depths 40, 41, 42, 126, 127, and 128. Each profile also exercises
the existing expression work-exhaustion and synchronized cancellation controls
in lax, strict, and strict2 modes. The separate uninstrumented Debug and Release
profile passes the same six depths. Matching pre-correction observations retain
the ASan failure at 42; their exit status and diagnostics are not rewritten.

The reviewed 42-row control passes under ASan and TSan. Its additional row-33
assertion checks the complete expected conditional AST and source frames. The
original raw `unsupported AST published` failure remains retained and is not
reported as a pass.

The historical full-control TSan exit 132 and its `__tsan_func_entry` trace
remain unresolved: the focused TSan repetition passes both before and after the
edit, so this correction is not claimed to explain or fix that historical
observation. This local work does not close Linux LSan attribution, the Linux
candidate TSan lane, or full hosted qualification.
