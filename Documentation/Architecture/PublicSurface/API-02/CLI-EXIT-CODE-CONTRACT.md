# Exit codes — proposal only

Current caught failures exit 1; success, including missing/dynamic/cycle dependency findings, exits 0. `SIGINT` handling and asynchronous task cancellation have not been independently qualified. Existing scripts commonly test zero versus nonzero, but scripts checking exactly 1 would see a breaking change.

A candidate taxonomy is 0 success, 2 invalid invocation, 3 input/encoding, 4 syntax, 5 render, 6 resource exhaustion, 7 output/filesystem, 8 observed `CancellationError`, 70 internal software failure. These assignments are not ratified or implemented. Do not equate application cancellation with signal 2 or claim that 130 is always produced: an actual signal termination is an operating-system process event and must be recorded separately from a normal exit. Distinguish unexpected host failures after API-01 error policy is decided.

Recovering output with error diagnostics must not be presented as error-free; a future opt-in fail-on-error-diagnostics policy and its exit value require ratification. Dependency findings stay exit 0 unless an explicit future fail-on-finding option is selected. Preserve old `analyze` schemas and provide migration evidence for exact-status users. Priority when several errors coexist is not yet fixed.
