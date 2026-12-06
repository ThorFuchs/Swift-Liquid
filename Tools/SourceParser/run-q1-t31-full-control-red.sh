#!/bin/bash
# Rebuild the retained async-control probe with current branch sources.
set -uo pipefail
root=$1
sanitizer=$2
out=$3
shift 3
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
tools="$root/Tools/SourceParser"
command=(swiftc -swift-version 6 -parse-as-library -Onone -sanitize="$sanitizer" -j 2
  -module-cache-path "$out/cache" -module-name LiquidExperiment
  "${sources[@]}" "$tools/SourceParser.swift" "$tools/Framing.swift"
  "$tools/PrimaryExpression.swift" "$tools/FrameTape.swift" "$tools/DirectAssembly.swift"
  "$tools/Q1T31FullControlDepthProbe.swift" -o "$out/probe")
printf '%q ' "${command[@]}" > "$out/build.command"
printf '\n' >> "$out/build.command"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
build=$?
printf '%s\n' "$build" > "$out/build.exit"
if [ "$build" != 0 ]; then exit "$build"; fi
for depth in "$@"; do
  name="depth-$depth"
  set +e
  Q1_T30_DEPTH="$depth" "$out/probe" expression-resources > "$out/$name.stdout" 2> "$out/$name.stderr"
  status=$?
  set -e
  printf '%s\n' "$status" > "$out/$name.exit"
done
