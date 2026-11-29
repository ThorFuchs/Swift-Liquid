#!/bin/bash
# All cases are data. No fixture-selected Ruby, callback, or executable.
set -euo pipefail
root=$1
platform=$2
out="$root/sp01-receipts"
bin="$root/build-sp01-v3"
repeat=${3:-}
if [ -n "$repeat" ]; then out="$root/repeat-$repeat"; fi
mkdir "$out"
clock() {
  if [ "$platform" = linux ]; then
    date +%s%N
  else
    /usr/bin/perl -MTime::HiRes=time -e 'printf "%.0f\n",time()*1e9'
  fi
}
test -x "$bin/historical/probe"
test -x "$bin/corrected/probe"
test -x "$bin/integrated/probe"
if [ "$platform" = linux ]; then sha256sum "$bin/"*/probe; else shasum -a 256 "$bin/"*/probe; fi > "$out/binaries.sha256"
swift --version > "$out/swift-version.txt"
date -u '+%FT%TZ' > "$out/calibration-start.utc"
run() {
  local name=$1
  shift
  local before pid watch status
  before=$(clock)
  "$@" > "$out/$name.json" 2> "$out/$name.stderr" & pid=$!
  (sleep 45; kill -TERM "$pid" 2>/dev/null || true) & watch=$!
  printf '%s\n' "$pid" > "$out/$name.pid"
  status=0
  wait "$pid" || status=$?
  local after
  after=$(clock)
  kill "$watch" 2>/dev/null || true
  wait "$watch" 2>/dev/null || true
  printf '%s\n' "$status" > "$out/$name.exit"
  printf '%s\n' "$((after-before))" > "$out/$name.external-ns"
  test "$status" = 0
}
if [ -z "$repeat" ]; then
  for round in {0..6}; do
    if (( round % 2 == 0 )); then order='clocked unclocked'; else order='unclocked clocked'; fi
    for flag in $order; do
      run "cal-${round}-${flag}" "$bin/historical/probe" benchmark oracle combining 500000 "$flag"
    done
  done
  date -u '+%FT%TZ' > "$out/calibration-end.utc"
  run controls "$bin/integrated/probe" controls
  for variant in slice structural; do
    run "compare-$variant" "$bin/integrated/probe" observe "$variant" "$root/inputs.json"
    run "approval-$variant" "$bin/integrated/probe" observe "$variant" "$root/approved-policy-inputs.json"
  done
fi
date -u '+%FT%TZ' > "$out/benchmark-start.utc"
for row in combining:500000 combining-accepted:500000 combining-rejected:500000 combining-accepted:65536 dense:128 dense:256 dense:512 dense:1024 dense:4096 marker-free:250000 independent:512 ordinary:512; do
  kind=${row%:*}; size=${row#*:}
  if [ -z "$repeat" ]; then rounds="0 1 2 3 4 5 6"
  elif [ "$repeat" = "$kind-$size" ]; then rounds="7 8 9 10 11 12 13"
  else continue
  fi
  for round in $rounds; do
    case $(( round % 4 )) in
      0) order='historical corrected slice structural';;
      1) order='corrected slice structural historical';;
      2) order='slice structural historical corrected';;
      3) order='structural historical corrected slice';;
    esac
    for name in $order; do
      case "$name" in slice|structural) exe="$bin/integrated/probe";; *) exe="$bin/$name/probe";; esac
      run "bench-${kind}-${size}-${round}-${name}" "$exe" benchmark "$name" "$kind" "$size"
    done
  done
done
date -u '+%FT%TZ' > "$out/benchmark-end.utc"
