#!/bin/bash
# Acceptance control for admitted lookup depths in unoptimized sanitizers.
set -euo pipefail
root=$1
out=$2
"$root/Tools/SourceParser/run-q1-t31-full-control-red.sh" "$root" address "$out/address" 40 41 42
"$root/Tools/SourceParser/run-q1-t31-full-control-red.sh" "$root" thread "$out/thread" 40 41 42 126 127 128
failures=0
for row in address:40 address:41 address:42 thread:40 thread:41 thread:42 thread:126 thread:127 thread:128; do
  sanitizer=${row%:*}; depth=${row#*:}
  status=$(cat "$out/$sanitizer/depth-$depth.exit")
  if [ "$status" != 0 ]; then
    printf '%s depth %s failed with exit %s\n' "$sanitizer" "$depth" "$status" >&2
    failures=$((failures + 1))
  fi
done
test "$failures" = 0
