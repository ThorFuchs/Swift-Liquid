# Parser resource audit probes

These are qualification-only controls. They do not alter the checked-in runtime. The generator refuses Git checkouts, pins all four source-file hashes, and inserts counters or synchronization hooks into a disposable archive of the integrated baseline. Do not copy the instrumented files back into `Sources`.

With Swift 6.4+, Python 3.12+ and at least 1 GiB of free scratch capacity, from this audit branch run:

```sh
/opt/homebrew/bin/python3 -B Tools/ParserResourceAudit/reproduce.py --output /private/tmp/sl21-02c1-reproduction
```

The output directory must not exist and must be outside the checkout. It retains the generated shadow, source-hash map, build command, compiler log, test stdout/stderr and status files. The outer command succeeds only if the work controls pass, changed-source reinstrumentation is rejected, and the cancellation program exits 1 with the exact expected RED observations. `cancellation-red.exit` must remain 1: the outer process does not convert the failing cancellation assertions into passing behavior.

Counters measure selected loop body entries and requested comment-suffix bytes, not total work or actual allocation; they introduce overhead. Synchronization pauses a worker at selected hook points and cancels it before releasing the gate; only `CancellationError` counts as a cancellation observation. The probes intentionally do not implement or authorize a production fix.
