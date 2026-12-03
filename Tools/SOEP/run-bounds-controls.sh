#!/bin/bash
set -euo pipefail
src=$1;out=$2;mkdir -p "$out"
ulimit -c 0
for mode in debug optimized;do
 if [ "$mode" = debug ];then flag=-Onone;else flag=-O;fi
 for name in InvalidSpanRange InvalidRawLoad;do
  base="$out/$mode-$name"
  swiftc -swift-version 6 "$flag" -module-name SOEPProbe -module-cache-path "$out/cache" "$src/Tools/SOEP/Negative/$name.swift" -o "$base" > "$base.build.stdout" 2> "$base.build.stderr"
  code=0;"$base" > "$base.stdout" 2> "$base.stderr" || code=$?
  printf '%s\n' "$code" > "$base.exit";test "$code" != 0
  if [ "$mode" = debug ];then
   if [ "$name" = InvalidSpanRange ];then grep -q 'Index range out of bounds' "$base.stderr";else grep -q 'Byte offset range out of bounds' "$base.stderr";fi
  fi
 done
done
