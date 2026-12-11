#!/bin/bash
# Focused failing control. Every input is locally authored, deterministic data.
set -uo pipefail
root=$1
sanitizer=$2
out=$3
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
tools="$root/Tools/SourceParser"
command=(swiftc -swift-version 6 -parse-as-library -Onone -sanitize="$sanitizer" -j 2
  -module-cache-path "$out/cache" -module-name LiquidExperiment
  "${sources[@]}" "$tools/SourceParser.swift" "$tools/Framing.swift"
  "$tools/PrimaryExpression.swift" "$tools/FrameTape.swift" "$tools/DirectAssembly.swift"
  "$tools/Q1T31DeepAccessProbe.swift" -o "$out/probe")
printf '%q ' "${command[@]}" > "$out/build.command"
printf '\n' >> "$out/build.command"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
build=$?
printf '%s\n' "$build" > "$out/build.exit"
if [ "$build" != 0 ]; then exit "$build"; fi
failures=0
for mode in lax strict strict2; do
  for depth in 40 41 42; do
    name="$mode-$depth"
    set +e
    "$out/probe" "$depth" "$mode" > "$out/$name.stdout" 2> "$out/$name.stderr"
    status=$?
    set -e
    printf '%s\n' "$status" > "$out/$name.exit"
    if [ "$status" != 0 ]; then failures=$((failures + 1)); fi
  done
done
printf 'failed admitted-depth controls: %s\n' "$failures" >&2
test "$failures" = 0
