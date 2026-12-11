#!/bin/bash
# All cases are data. No fixture-selected Ruby, callback, or executable.
set -euo pipefail
root=$1
platform=$2
out="$root/qualified"
bin="$3/build-sp01-v3"
current="$root/green-build/probe"
previous="$root/sp011-probe"
tools=$(cd "$(dirname "$0")" && pwd)
repeat=${4:-}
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
test -x "$bin/preserved/probe"
test -x "$bin/integrated/probe"
test -x "$current"
test -x "$previous"
if [ "$platform" = linux ]; then sha256sum "$bin/"*/probe "$previous" "$current"; else shasum -a 256 "$bin/"*/probe "$previous" "$current"; fi > "$out/binaries.sha256"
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
  run controls "$current" controls
  run comment-boundaries "$current" comment-boundaries combined "$tools/CommentBoundaryCases.json"
  run comment-cancellation "$current" comment-cancellation
  run comment-work "$current" comment-work
  run observe "$current" observe combined "$root/inputs.json"
  run primary "$current" primary combined "$root/primary-inputs.json"
  run expression-resources "$current" expression-resources
  run approvals "$current" observe combined "$root/approved-policy-inputs.json"
fi
date -u '+%FT%TZ' > "$out/benchmark-start.utc"
for row in combining:500000 combining-accepted:500000 combining-rejected:500000 combining-accepted:65536 dense:128 dense:256 dense:512 dense:1024 dense:4096 marker-free:250000 independent:512 ordinary:512; do
  kind=${row%:*}; size=${row#*:}
  if [ -z "$repeat" ]; then rounds="0 1 2 3 4 5 6"
  elif [ "$repeat" = "$kind-$size" ]; then rounds="7 8 9 10 11 12 13"
  else continue
  fi
  for round in $rounds; do
    variants=(historical preserved corrected slice sp011 combined)
    for ((slot=0;slot<6;slot++)); do
      name=${variants[$(((round+slot)%6))]}
      variant="$name"
      case "$name" in
       slice) exe="$bin/integrated/probe";;
       sp011) exe="$previous"; variant=combined;;
       combined) exe="$current";;
       *) exe="$bin/$name/probe";;
     esac
      run "bench-${kind}-${size}-${round}-${name}" "$exe" benchmark "$variant" "$kind" "$size"
    done
  done
done
for row in identifier:4096 literal:4096 integer:4096 wide-args:512 overflow:2048 deep-keys:32; do
  kind=${row%:*}; size=${row#*:}
  if [ -z "$repeat" ]; then rounds="0 1 2 3 4 5 6"
  elif [ "$repeat" = "$kind-$size" ]; then rounds="7 8 9 10 11 12 13"
  else continue
  fi
  for round in $rounds; do
    if ((round % 2 == 0)); then order='oracle combined'; else order='combined oracle'; fi
    for variant in $order; do
      run "expr-$kind-$size-$round-$variant" "$current" benchmark "$variant" "$kind" "$size"
    done
  done
done
date -u '+%FT%TZ' > "$out/benchmark-end.utc"
