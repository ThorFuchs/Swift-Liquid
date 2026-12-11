#!/bin/bash
# Run the source-bound 42-row control with its added exact conditional AST check.
set -euo pipefail
root=$1
sanitizer=$2
out=$3
mkdir -p "$out/cache"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
tools="$root/Tools/SourceParser"
command=(swiftc -swift-version 6 -parse-as-library -Onone -sanitize="$sanitizer" -j 2
  -module-cache-path "$out/cache" -module-name LiquidExperiment
  "${sources[@]}" "$tools/SourceParser.swift" "$tools/Framing.swift"
  "$tools/PrimaryExpression.swift" "$tools/FrameTape.swift" "$tools/DirectAssembly.swift"
  "$tools/Q1T31ReviewedControlProbe.swift" -o "$out/probe")
printf '%q ' "${command[@]}" > "$out/build.command"
printf '\n' >> "$out/build.command"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
swift --version > "$out/swift.txt"
"$out/probe" controls > "$out/controls.stdout" 2> "$out/controls.stderr"
