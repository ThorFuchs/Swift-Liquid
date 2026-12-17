# Swift-Liquid compared with Ruby Liquid

Development-only tooling. It adds no products or dependencies to the root package,
and Ruby is never a dependency of Liquid.

This directory measures Swift-Liquid against Shopify's original Ruby engine on one
machine, with the same templates, data and partials, and checks that both engines
render byte-identical output. The README charts are generated from its results.

| Piece | Pin |
| --- | --- |
| Ruby Liquid | `liquid` 5.14.0 from RubyGems, locked with checksums in [Gemfile.lock](Gemfile.lock); the same release as the conformance reference (`Shopify/liquid@4e39ae4`) |
| Ruby | 4.0.1, measured twice: interpreter (`--disable-yjit`) and YJIT (`--yjit`) |
| Swift-Liquid | the checked-out commit, release build of [Sources/RubyComparison](Sources/RubyComparison/main.swift), Swift 6.4 |
| Workloads | [Workloads.json](Workloads.json) and [Fixtures](Fixtures/) (`generate.py` regenerates the JSON data byte for byte) |

## Method

- Each engine runs in its own process. Processes alternate in the order
  Ruby, Ruby+YJIT, Swift, then reversed, for six rounds by default, so slow drift
  on the machine hits every engine alike.
- Every workload is timed three ways: parse only, render of an already parsed
  template, and parse + render. One sample is the mean time per iteration over
  the workload's iteration count (2,000 for the small templates, 20 for `blog`
  and `table`). Each process takes three warm-up samples, then 15 timed samples.
- The reported value is the median over rounds of each round's sample median;
  the result file also keeps every raw sample and the spread across rounds.
- Swift renders from a detached task, as a server request handler would, through
  the public `LiquidEngine.render(_:context:templates:)` API with `LiquidLimits.site`.
  Ruby uses `Liquid::Template.parse` and `render!` with a file system for partials.
  Both use the same custom filter (`host_label`) and `TZ=UTC`.
- Data loading (JSON parsing) is outside every timed loop.
- The run fails unless all engines rendered the same bytes for every workload.

| Workload | What it exercises |
| --- | --- |
| `interpolation`, `filter-chain` | one output tag, a chain of string filters with HTML escaping |
| `loop` | `for` with `forloop` over three objects |
| `partial` | `render` of a small partial with an argument |
| `date` | `date` with `%F %T %:z %N` on an ISO 8601 timestamp |
| `custom-filter` | a host-registered filter with positional and named arguments |
| `blog` | a 100-post blog page: `where`, `sort`, `map`, `uniq`, `capture`, `case`, `cycle`, a partial per post |
| `table` | a 1,000-row table with `cycle`, `times`, `round`, `append` |

## Reproduce

Requirements: Swift 6.4, Ruby 4.0.1 with Bundler, Python 3. On macOS install
Ruby 4.0.1 with your version manager of choice; on Linux the
[workflow](../../.github/workflows/ruby-comparison.yml) does the same on a fresh
GitHub-hosted Ubuntu runner.

```sh
# Timing only:
python3 -B Scripts/compare_with_ruby.py measure --machine-label "MacBook Pro M4 Pro" \
  --output Artifacts/ruby-comparison
# Timing, then liquid-spec-reviewed, reference lane, Golden Liquid tests and charts
# for the same commit (needs the pinned checkouts and the LiquidSpecAdapter gems):
python3 -B Scripts/compare_with_ruby.py all --spec-path /path/to/liquid-spec \
  --reference-path /path/to/liquid --machine-label "MacBook Pro M4 Pro"
```

The checkout directory must be named `Swift-Liquid` (SwiftPM derives the package
identity from it).

The pinned gems go to a temporary directory outside the repository (or `--gem-path`).
To redraw the README charts from a result and a compatibility record:

```sh
python3 -B Scripts/compare_with_ruby.py chart --results Tools/RubyComparison/Results/<run>/results.json \
  --compatibility Tools/RubyComparison/Results/<run>/compatibility.json --output-dir Documentation/Images
```

The compatibility record condenses the `liquid-spec-reviewed` and `reference`
lanes and the Golden Liquid test run for the same commit. `Results/` keeps each
published run: `results.json` (every raw sample, machine, tool versions, output
digests), `compatibility.json` and the reviewed liquid-spec result.

## Reading the numbers

This is a comparison on one machine, not the controlled release timing of
[Performance.md](../../Documentation/Performance.md). Shared or virtual machines are
noisy; compare the ratios, not absolute microseconds across machines. Ruby with
YJIT, Ruby's production JIT compiler, is the strongest pure-Ruby baseline and the
one the README chart uses. The optional C extension `liquid-c` is not measured.
