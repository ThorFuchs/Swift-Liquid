# Independent Liquid specification adapter

Development-only, macOS JSON-RPC 2.0 executable using the public `Liquid` module.
It adds no products or dependencies to the root package. The companion Ruby driver
uses Shopify's real pinned `AdapterRunner#run_single` and its unchanged comparator.
It runs functional checks only, including the partials suite without timing.

The full runner uses pinned, inert fixture preparation and fail-closed selection.
It never invokes upstream `SpecLoader` or fixture Ruby expressions. The SL21-01B
candidate uses the existing host-object transport only for 56 exact standard Drop
identities, with the original global Drop exclusion retained. The two generated
cases use closed materialization of inputs 28 and 705, derived from the retained
seeded outputs; this does not replay the historical generator sequence. Raw
verdicts remain separate from the reviewed historical checksum projection. See
[SL21-01B](../../Documentation/ControlTower/SL21-01B.md).

## Reproduce

Use clean checkouts outside the repository at the commits in [Pins.json](Pins.json).
Use Ruby 4.0.1, Date 3.5.1 and Time 0.4.2. Install the development gems from
[Gemfile](Gemfile) into an external `GEM_HOME` with Bundler, then preserve its lockfile
with the run. The packet records every loaded gem; neither Ruby nor these gems are
runtime dependencies of Liquid. Do not evaluate templates as Ruby code.

```sh
export LIQUID_RUBY=/path/to/ruby-4.0.1/bin/ruby
export PATH="$(dirname "$LIQUID_RUBY"):$PATH"
# Set GEM_PATH to the isolated development gem installation.
python3 Scripts/ci.py --lane liquid-spec \
  --spec-path /path/to/pinned/liquid-spec \
  --reference-path /path/to/pinned/liquid
```

`Artifacts/liquid-spec/independent/` contains command logs and a source-bound receipt.
Its `spec/` directory contains `ELIGIBILITY_MATRIX.json`, `SPEC_RUNS.json` and raw
JSON-RPC traces with source/context/partial inputs replaced by SHA-256 digests.
Nonzero exits are expected while mismatches remain; they are never a qualification
pass. Each excluded variant has a reason. A source case may expand into multiple
parser-mode variants; unsupported `warn` records remain visible.

The adapter intentionally replaces the upstream JSON-RPC Ruby wrapper: at this pin
that wrapper handles compile `result.error` but loses render `result.error`.
Our bridge preserves it. The upstream subprocess also kills immediately after
`quit`; our subclass waits for clean exit and records status. Failed exchanges
fail the current case; the next compile can initialize a fresh process. No case
is retried to obtain a passing result. Both adaptations are local to tooling.

Read [the LQ1 contract and verdict](../../Documentation/LQ1/README.md),
[adapter limits](../../Documentation/LQ1/ADAPTER_LIMITS.md) and the
[pinned upstream protocol](https://github.com/Shopify/liquid-spec/blob/84bf25e0edbca5f7e530574788b0f875ab331f50/docs/json-rpc-protocol.md).

R2 records the original upstream `result.passed?` unchanged in `upstreamVerdict`
and `comparison`. The separate `qualificationComparison` retains LQ1's stricter
phase/operational checks. Diagnostic dimensions are explanatory, never a
replacement comparator. See [R2 evidence semantics](../../Documentation/Records/Conformance/LQ1-R2/README.md).
The observed phase follows the JSON-RPC operation: syntax errors returned while
rendering a lazily parsed partial are render-phase failures, while their
reported error family and original partial-local line remain syntax evidence.

## Reviewed reference conflicts

The raw `liquid-spec` lane remains unchanged and reports the upstream verdict,
including its nonzero exit when the five cases in [issue #170](https://github.com/Shopify/liquid-spec/issues/170)
fail. The separate reviewed profile runs that same lane first and admits only
the exact pinned case identities, fixture digests, modes, outcomes and independent
Ruby observations in `ReviewedConflicts.json`:

```sh
python3 -B Scripts/ci.py --lane liquid-spec-reviewed \
  --spec-path /path/to/liquid-spec --reference-path /path/to/liquid \
  --output-root /path/outside/the/checkout
```

Its successful status is `passed-with-reviewed-reference-conflicts`, with zero
unexpected failures. The five remain raw failures, not passes. `review/REVIEWED_RESULT.json`
records both views, pinned source and checksums; `review/EXCLUSION_AUDIT.json`
lists each not-executed case and its recorded reason. The raw runner's complete
evidence remains under `independent/`. Changed fixtures, selections, conflict
outcomes, missing evidence, new failures or a conflict that starts passing fail
the reviewed profile until it is reassessed. No suite result grants release or
complete-language acceptance.

The historical population contained 488 unexecuted variants. `ExclusionCandidates.json`
identifies 56 filesystem-callback cases with no `include` or `render` word in their
supplied sources and two range-metadata cases without resource limits. These 58
are individually admitted only while their identity, fixture bytes and relevant
conditions remain unchanged. `review/ADMISSION_AUDIT.json` records each actual
suite and Ruby-reference outcome. Other exclusions remain separately visible.

Five further individually identified cases cover a comment-only filesystem
callback, three missing-file diagnostics and the pinned loader's exact
100,000-character `LongString` materialization. Their narrowly checked feature
exceptions never bypass unrelated transport checks or change the comparator.

## MethodDrop cases

`Scripts/ci.py --lane method-drop --spec-path PATH --reference-path PATH` runs
three fixed and two generated MethodDrop fixtures through Shopify's unchanged
`AdapterRunner` comparator against both Swift and the pinned Ruby reference.
For the two generated fixtures, the lane checks their exact pinned shapes and
then exhaustively constructs their declared integer ranges (100 square inputs
and 1,000 echo inputs) using a closed implementation. It never evaluates fixture
expressions or invokes the upstream loader that does so. This is exhaustive for
the two declared input ranges, not a replay of the full suite's random-number
sequence. It is recorded as two fixture variants and 1,100 materializations.

The lane checks fixture bytes and identity, uses safe YAML loading, and fails
closed on changed shapes. Its separate results do not change the full-suite
selector, raw verdict, five reviewed conflicts, or claims about other Drop
classes. Optional `--output-root` places the receipt, per-case result, protocol
checks and RPC trace outside the checkout.

## Fixed IndexDrop cases

`Scripts/ci.py --lane index-drop --spec-path PATH --reference-path PATH` runs
the three pinned, fixed IndexDrop cases through the same upstream comparator
and Ruby reference. It verifies the fixture digest and identities, reads YAML as
data, and disables dynamic Ruby evaluation. Protocol checks also exercise
negative, string, boolean, floating-point and missing keys. The result is
separate from the unchanged full-suite selector and its historical exclusions.

## Fixed BooleanDrop cases

`Scripts/ci.py --lane boolean-drop --spec-path PATH --reference-path PATH`
checks 22 fixed pinned BooleanDrop cases with the upstream comparator and pinned
Ruby reference. The lane hashes each fixture and safely decodes only the selected
YAML nodes, without evaluating fixture-supplied Ruby. Results remain separate
from the unchanged full-suite selection and historical exclusions.

## Fixed NumberDrop cases

`Scripts/ci.py --lane number-drop --spec-path PATH --reference-path PATH` runs
three fixed, checksum-bound NumberDrop cases using the pinned Ruby reference and
unchanged upstream comparator. It disables dynamic Ruby evaluation and admits
only the explicit native-width integer shape. Results are separate from the
unchanged full-suite selector and historical exclusions.

## Fixed StringDrop cases

`Scripts/ci.py --lane string-drop --spec-path PATH --reference-path PATH`
checks five fixed StringDrop cases, including the two direct array-element
cases, against the unchanged upstream comparator and pinned Ruby reference.
The lane verifies exact source digests and identities, decodes only selected
YAML nodes as data and forbids dynamic Ruby evaluation. It does not change
the full-suite selector or admit arbitrary nested host objects.

## Fixed SequenceDrop cases

`Scripts/ci.py --lane sequence-drop --spec-path PATH --reference-path PATH`
checks five fixed, hash-pinned SequenceDrop cases using the unchanged upstream
comparator and pinned Ruby reference. It loads selected YAML nodes as data and
disables dynamic Ruby evaluation. The finite snapshot and its results do not
change the full-suite selector or admit arbitrary host iterators.


## Fixed NestedDrop cases

`Scripts/ci.py --lane nested-drop --spec-path PATH --reference-path PATH`
checks five fixed, hash-pinned cases using the unchanged upstream comparator and
pinned Ruby reference. It safely reads selected YAML nodes and forbids dynamic
Ruby evaluation. This targeted lane does not change the full-suite selector.
The portable marker is root-level only and uses a native-width integer; the
reference's arbitrary-precision integers and extra JSON test filter remain
outside its qualified scope.


## Fixed NilDrop cases

`Scripts/ci.py --lane nil-drop --spec-path PATH --reference-path PATH` checks
three fixed, hash-pinned cases with the pinned Ruby reference and unchanged
upstream comparator, while forbidding dynamic Ruby evaluation. The exact
standard NilDrop's `to_liquid` yields nil; the root-only portable marker is
admitted as a present typed null. This does not change the full-suite selector
or admit arbitrary nested markers or other host classes as null.


## Fixed OpaqueDrop cases

`Scripts/ci.py --lane opaque-drop --spec-path PATH --reference-path PATH` checks
three fixed, hash-pinned cases against the pinned Ruby reference with the
unchanged upstream comparator. It safely reads selected YAML nodes and forbids
dynamic Ruby evaluation. The root-only marker has empty parameters and does
not change the full-suite selector or qualify the suite's extra JSON test filter.


## Fixed raising ErrorDrop case

`Scripts/ci.py --lane error-drop --spec-path PATH --reference-path PATH` checks
one fixed, hash-pinned raising-mode case against the pinned Ruby reference and
unchanged upstream comparator. The runner additionally requires an actual
render-error outcome, so a missing expected error cannot become a pass. It reads
selected YAML as data and forbids dynamic Ruby evaluation. Inline partial
recovery is covered by a separate targeted lane; general Drop RPC remains outside
this lane.


## Fixed inline ErrorDrop case

`Scripts/ci.py --lane error-drop-inline --spec-path PATH --reference-path PATH`
checks one hash-pinned inline partial case through the unchanged comparator and
pinned Ruby reference. The runner separately requires the actual recovered
diagnostic from both engines; it is not counted as an error-free render. It
reads only selected YAML nodes and forbids dynamic Ruby evaluation. The
full-suite selector and all historical holds remain unchanged.
