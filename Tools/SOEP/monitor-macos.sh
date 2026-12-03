#!/bin/bash
set -euo pipefail
src=$1;bin=$2;cal=$3;out=$4
monitor="$out.monitor.log"
record(){ n=$(ps -Ao stat,comm | awk '$2 ~ /swift-frontend/ && $1 !~ /^Z/ {n++} END {print n+0}');printf '%s %s\n' "$(date -u '+%FT%TZ')" "$n" >> "$monitor"; }
record;test "$n" = 0
python3 "$src/Tools/SOEP/measure.py" "$bin/primitive" "$bin/ast" "$cal" "$out" > "$out.driver.log" 2>&1 & pid=$!
while kill -0 "$pid" 2>/dev/null;do sleep 3;record;done
code=0;wait "$pid" || code=$?;record;printf '%s\n' "$code" > "$out.driver.exit"
test "$code" = 0;test "$(awk '$2 != 0 {n++} END {print n+0}' "$monitor")" = 0
