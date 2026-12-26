#!/usr/bin/env bash
# Temporary diagnostic (never merged): time the custom-filter parse-and-render path on macOS
# for each first-parent main commit between 4.0.3's base and 4.1.0.
set -euo pipefail
COMMITS="d18b879 65790a3 d76794d 8e09d60 adcf880 ee0f556 3421a97 97fb022 c71de18 bd8ec0e"
ROOT=$(pwd); W=$RUNNER_TEMP/diag; mkdir -p $W
for c in $COMMITS; do
  mkdir -p $W/$c; git worktree add -q --detach $W/$c/Swift-Liquid $c
  mkdir -p $W/$c/probe/Sources/H; cp $ROOT/diag/probe.swift $W/$c/probe/Sources/H/main.swift
  cat > $W/$c/probe/Package.swift <<PKG
// swift-tools-version: 6.4
import PackageDescription
let package = Package(name: "Probe", platforms: [.macOS(.v15)],
  dependencies: [.package(path: "../Swift-Liquid")],
  targets: [.executableTarget(name: "H", dependencies: [.product(name: "Liquid", package: "Swift-Liquid")])])
PKG
  (cd $W/$c/probe && swift build -c release --product H >/dev/null && echo "built $c")
done
OUT=$W/results.txt; : > $OUT
for round in 1 2 3; do
  for c in $COMMITS; do echo "$c $($W/$c/probe/.build/release/H)" >> $OUT; done
  for c in $(echo $COMMITS | tr ' ' '\n' | tail -r 2>/dev/null || echo $COMMITS | tr ' ' '\n' | tac); do echo "$c $($W/$c/probe/.build/release/H)" >> $OUT; done
done
cat $OUT
python3 - "$OUT" "$COMMITS" <<'PY' | tee -a "$GITHUB_STEP_SUMMARY"
import sys, statistics as st
from collections import defaultdict
rows = defaultdict(list)
for line in open(sys.argv[1]):
    c, *v = line.split(); rows[c].append([float(x) for x in v])
print("| commit | string entry, custom | reused, custom | parse only | parse + render(parsed) | string entry, plain |")
print("|---|---:|---:|---:|---:|---:|")
for c in sys.argv[2].split():
    m = [st.median(col) for col in zip(*rows[c])]
    print(f"| {c} | " + " | ".join(f"{x/1000:.2f} µs" for x in m) + " |")
PY
