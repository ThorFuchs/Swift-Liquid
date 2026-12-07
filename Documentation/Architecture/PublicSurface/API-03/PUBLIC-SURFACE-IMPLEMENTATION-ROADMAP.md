# Implementation roadmap — proposed

| Increment | Work | Dependency and acceptance evidence |
|---|---|---|
| API-I01 | `compile`, typed composition/report, compatibility forwarders, explicit rejection and admission ordering. | Independently developable against current parser, but final source/location and Q1 integration must reconcile; grouped source/behavior/mode/limits/callback tests, 2.x consumers and 80-call transition matrix. |
| API-I02 | Stable diagnostic vocabulary, failure conversion and source projection. | Requires SOEP production source-provenance integration for new exact ranges; no fabricated locations; cancellation and foreign-error/CLI tests. |
| CLI-I01 | Typed command model, aliases, stdin ownership, safe destinations and structured diagnostics/exits. | Can start independently using existing library; final stable error mapping depends on API-I02; filesystem symlink/hardlink/race, old schema and signal tests. |
| DX-I01 | Public consumer documentation, command-specific help, version provenance and migration. | Can draft independently; executable examples depend on API-I01/CLI-I01. Completion/manual/binary distribution are deferred. |
| Grammar completion | Finish standard tag and mode grammar under the separate SOEP plan. | Requires final grammar integration; this design does not certify it. |
| Release qualification | Conformance, all supported platforms, sanitizer and performance, CLI schemas and delivery. | Requires complete Q1/parser and cross-platform gates; no waiver or release authorization. |

Evidence for API-01/API-02 remains immutable. No increment may modify the frozen Q1 candidate in place, reset a budget, weaken sandbox security or invent source provenance.
