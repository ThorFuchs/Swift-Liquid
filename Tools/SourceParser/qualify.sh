#!/bin/bash
# All cases are data. No fixture-selected Ruby, callback, or executable.
set -euo pipefail
root=$1
platform=$2
out="$root/qualified-receipts"
bin="$root/build-v4"
if [ "${3:-}" = repeat-dense ]; then
  out="$root/qualified-dense-repeat"
fi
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
if [ "${3:-}" = repeat-dense ]; then
  for round in {7..13}; do
    case $(( round % 3 )) in
      0) order='historical corrected slice';;
      1) order='corrected slice historical';;
      2) order='slice historical corrected';;
    esac
    for name in $order; do
      if [ "$name" = slice ]; then exe="$bin/integrated/probe"; else exe="$bin/$name/probe"; fi
      run "bench-dense-512-${round}-${name}" "$exe" benchmark "$name" dense 512
    done
  done
  exit 0
fi
for round in {0..6}; do
  if (( round % 2 == 0 )); then order='clocked unclocked'; else order='unclocked clocked'; fi
  for flag in $order; do
    run "cal-${round}-${flag}" "$bin/historical/probe" benchmark oracle combining 500000 "$flag"
  done
done
date -u '+%FT%TZ' > "$out/calibration-end.utc"
run controls "$bin/integrated/probe" controls
run compare-historical "$bin/historical/probe" observe oracle "$root/inputs.json"
run compare-corrected "$bin/corrected/probe" observe oracle "$root/inputs.json"
run compare-slice "$bin/integrated/probe" observe slice "$root/inputs.json"
date -u '+%FT%TZ' > "$out/benchmark-start.utc"
for row in combining:500000 combining:65536 two-region:65536 dense:128 dense:256 dense:512 dense:1024 dense:4096 marker-free:250000 independent:512 ordinary:512; do
  kind=${row%:*}; size=${row#*:}
  for round in {0..6}; do
    case $(( round % 3 )) in
      0) order='historical corrected slice';;
      1) order='corrected slice historical';;
      2) order='slice historical corrected';;
    esac
    for name in $order; do
      if [ "$name" = slice ]; then exe="$bin/integrated/probe"; else exe="$bin/$name/probe"; fi
      run "bench-${kind}-${size}-${round}-${name}" "$exe" benchmark "$name" "$kind" "$size"
    done
  done
done
date -u '+%FT%TZ' > "$out/benchmark-end.utc"
