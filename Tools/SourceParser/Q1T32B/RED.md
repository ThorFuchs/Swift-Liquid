# Q1-T32B retained RED

The exact 390-byte depth-127 witness is retained as `depth-127.liquid` with
SHA-256 `39a0702c2061e3e503d062935a3e28db46ca7adb8c87881af04eabcd7cc227db`.
The original full profile is retained as `HistoricalTrace.swift` with SHA-256
`fd4a1fb22ba5b5f120417db435d0ec86132d4038e070446a7df6dc53dcbe72fe`.
Baseline `fd7388c78a6332222d4b84b3c524ebe4a63222e0` reproduces the unoptimized
TSan failure; see the separately preserved Q1-T32A manifest and crash reports.
The historical probe generates the identical witness; future verification must
check byte equality against the retained file before executing the profile.
