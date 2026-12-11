# Q1-T32B retained RED

The exact 390-byte depth-127 witness is retained as `depth-127.liquid` with
SHA-256 `39a0702c2061e3e503d062935a3e28db46ca7adb8c87881af04eabcd7cc227db`.
The original full profile is retained as `HistoricalTrace.swift` with SHA-256
`fd4a1fb22ba5b5f120417db435d0ec86132d4038e070446a7df6dc53dcbe72fe`.
Baseline `fd7388c78a6332222d4b84b3c524ebe4a63222e0` reproduces the unoptimized
TSan failure; see the separately preserved Q1-T32A manifest and crash reports.
The historical probe generates the identical witness; future verification must
check byte equality against the retained file before executing the profile.

## Stored-witness RED controls

The new test-only `StoredWitnessProbe.swift` reads the retained file from disk,
checks its exact 390-byte UTF-8 round trip, and validates the produced lookup AST
with an iterative walker. The baseline was restored to
`fd7388c78a6332222d4b84b3c524ebe4a63222e0` / tree
`737f33c1d0b5ca1d0c1c4992d754f705b75265cc` before the control was built.

An initial `-Onone` unsanitized run also faulted (shell exit 138); that raw
attempt is retained separately and is not substituted for sanitizer evidence.
The corrected `-Onone -sanitize=thread -j 2` build, on macOS ARM64 with Swift
6.4.2, produced shell exit 132 in fresh processes for lax, strict, and strict2,
with no stdout or stderr. The numeric exit is retained without assigning a
signal from shell status alone; the predecessor crash reports and symbolication
remain the evidence for the recursive stack-guard cause. Each invocation was:

```sh
probe Tools/SourceParser/Q1T32B/depth-127.liquid <mode> 128 verify
```

The exact compiler invocation is retained in each run's `build.command`; compiler
identity, executable digest, input digest, stdout, stderr, and exit status are
under `Artifacts/Q1-T32B/RED-STORED-ONONE/` and
`Artifacts/Q1-T32B/RED-STORED-TSAN-EXACT/`. The retained source digest is
`39a0702c2061e3e503d062935a3e28db46ca7adb8c87881af04eabcd7cc227db`.
