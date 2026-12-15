# Swift-Liquid 4.0 evidence

Retained evidence for the requirements in
[ADR 0001](../../Architecture/Decisions/ADR-0001-Swift-JSON-Core-Dependency.md#required-evidence-for-40),
indexed by the [4.0 change register](../4.0-Change-Register.md#evidence).
`Scripts/record_4_0_evidence.py` writes every file here except this README from a
native and a wasi lane run on one clean, unchanged source, and refuses anything else.

| File | Content |
| --- | --- |
| `native-receipt.json` | Native lane receipt on Linux x86_64 (source revision, toolchain, commands, status) |
| `native-debug-tests.json`, `native-release-tests.json` | Every test function of the full profile and whether it completed |
| `wasi-receipt.json`, `wasi-summary.json`, `wasi-release-tests.json` | WASI lane receipt, runtimes and the full profile under wasmtime |
| `json-evidence.json` | ADR 0001 requirement → test functions; the script checks each completed in all three runs |
| `EVIDENCE-MANIFEST.sha256` | SHA-256 of every file above; `EVIDENCE-MANIFEST.sha256.sha256` seals the manifest |

Verify with `sha256sum -c EVIDENCE-MANIFEST.sha256.sha256 EVIDENCE-MANIFEST.sha256`
in this directory. The macOS lanes, the simulator compilation gates and the
installation lane run in CI on every pull request; WP8 binds them, and this record,
to the exact 4.0.0 release source.
