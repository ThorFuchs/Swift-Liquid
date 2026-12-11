# SOEP-S3.1: focused closure and Q1 handoff

Status: focused S3 source-admission blocker closed; complete SOEP-Q1
qualification remains outstanding. SOEP-D05 and its boundedness argument are
recorded in `SOEP-S31-ADMISSION.md`, which is part of the authority chain with
SOEP-ARCH-001, SOEP-D04 and `SOEP-S3-ARCHITECTURE.md`. The latter retains its
original blocked finding as historical evidence.

The focused GREEN executable source is commit
`59e4203deba2a574fcf66b98b160498aa60d8630`, tree
`6a54937da7c71c0b94421f597803444265fbc881`; it follows RED commit
`be4aa82d8c362dee1e95e350ceb30efe32ac9ec5`, tree
`6eb9fb2a9e2b50b6a27617872e6f86adfe07574a`. The existing parser budget and
public limits are unchanged; there is no production frontend cutover. The
diagnostic shadows instrument only disposable source copies.

The original RED reported two unrestricted source-level UTF-8 count
evaluations for each tested case. The GREEN bounded source controls pass on
macOS and Linux, including an actual non-contiguous bridged macOS string and a
test-only forced fallback on both platforms. With `sourceBytes=1` the bridged
macOS control observed two yielded units and returned `sourceBytes` even at
zero parser-work ceiling. The synchronized forced-fallback cancellation control
observed `CancellationError` at the 256th yielded unit, without publishing an
AST. A separate negative probe verifies the structural recount detector can
reject an injected unrestricted count. These observations do not measure
opaque Swift string internals.

The 21 historical exact/one-below work ceilings, work vectors, source-error
precedence, cancellation result and protected/authorized host callbacks were
repeated on both platforms and match the S3 baseline. The strict2 native
witness remains 46; the earlier 38 remains historical. Frame ownership and
dense-comment controls pass on both platforms; the 4,125-byte witness still
reports `[4125,4145,3074,0,3,1]`, with no repeated suffix materialization in
the native scanner. These are focused controls, not full reference qualification.

The retained seven-round rotated performance policy included all eight prior
configurations plus this candidate, using the same 32-parse workloads, frozen
oracle, calibration and thresholds. Fresh median milliseconds were:

| Platform | Workload | Frozen | Previous b113 | S3.1 | Material trigger |
| --- | --- | ---: | ---: | ---: | --- |
| macOS ARM64 | independent blocks | 8.150 | 12.200 | 12.180 | no |
| macOS ARM64 | 65,536-byte body | 0.875 | 4.194 | 4.466 | no |
| Linux ARM64 | independent blocks | 11.369 | 16.032 | 15.747 | no |
| Linux ARM64 | 65,536-byte body | 0.965 | 4.791 | 4.807 | no |

All original samples remain available. One macOS candidate independent-block
sample was approximately 30.08 ms; it was retained in the median and raw
receipt. The first attempted macOS preflight stopped before measurement because
an old baseline filename was absent; the rerun used the same checksum-verified
binary under its retained name and did not change policy. Compiler monitors
were clear for both completed runs. The result is not a general speedup claim.

The Q1 gate still requires the specified complete experimental reference and
production-corpus accounting, resource populations, full native/consumer
checks, sanitizers and complete performance population. Linux leak attribution
and a compatible TSan worker remain open until actually resolved. No raw
reference outcome is relabelled; no merge, tag, release, sanitizer waiver or
production parser cutover is implied.
