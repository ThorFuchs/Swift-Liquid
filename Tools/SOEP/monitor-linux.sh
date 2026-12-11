#!/bin/bash
set -euo pipefail
label=$1
monitor="$HOME/$label-monitor.log"
record(){ mac=$(ps -Ao stat,comm | awk '$2 ~ /swift-frontend/ && $1 !~ /^Z/ {n++} END {print n+0}'); linux=$(/usr/local/bin/multipass exec swift-ci-linux -- bash -lc 'ps -eo stat,comm | awk "\$2 ~ /swift-frontend/ && \$1 !~ /^Z/ {n++} END {print n+0}"' < /dev/null); printf '%s %s %s\n' "$(date -u '+%FT%TZ')" "$mac" "$linux" >> "$monitor"; }
record;test "$mac" = 0;test "$linux" = 0
/usr/local/bin/multipass exec swift-ci-linux -- bash "/home/ubuntu/sp022-work/$label-source/Tools/SOEP/run-linux-measure.sh" "$label" < /dev/null > "$HOME/$label-measure-driver.log" 2>&1 & pid=$!
while kill -0 "$pid" 2>/dev/null;do sleep 3;record;done
code=0;wait "$pid" || code=$?;record;printf '%s\n' "$code" > "$HOME/$label-measure-driver.exit"
test "$code" = 0;test "$(awk '$2 != 0 || $3 != 0 {n++} END {print n+0}' "$monitor")" = 0
