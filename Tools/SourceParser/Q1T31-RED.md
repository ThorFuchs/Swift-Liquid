# Q1-T31 deep-access sanitizer RED

Baseline: `aa9f1890c83e157dd4b21002afda508faddfbe78`, tree
`2c325e856f8281e03b44f388a2b62ec1f87bf527`.

The focused acceptance check is `check-q1-t31-depth-green.sh`. It rebuilds the
retained full-control probe with Swift 6.4.2, language mode 6, `-Onone`, and
each sanitizer. The probe's source and control logic are retained as
`Q1T31FullControlDepthProbe.swift`; it derives deep bracket-access expressions
from an integer depth and tests them on the existing asynchronous control path.

RED observation on this baseline: the full ASan control passes depth 40 and
41, then depth 42 exits 132 while the expression remains admitted by the
configured nesting limit 64. The captured LLDB trace stops in
`__sanitizer::mem_is_zero` -> `__asan_region_is_poisoned` -> `__asan_memcpy` ->
`SPExpressionReader.skipSpace`, with repeated recursive
`primary` / `lookups` / `namedPrimary` frames. This is consistent with
instrumented stack exhaustion in the product parser; no invalid source span,
AST publication or explicit product trap is shown.

The same retained TSan control passed the focused depths 40, 41, 42, 126, 127
and 128 in the repeated run. An earlier TSan exit 132 and symbolicated
`__tsan_func_entry` trace remain preserved separately in Q1-T30. They were not
reproduced in this focused repetition, so this RED does not claim that the
ASan finding explains the TSan observation.

This test-only commit preserves the candidate. A later parser edit must be a
separate GREEN commit and must pass this script, the adjacent expression and
ownership controls, and the required semantic, work and cancellation checks.
