#!/bin/bash
set -euo pipefail
root=$1
out=$2
sanitizer=${3:-none}
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
tools="$root/Tools/SourceParser"
sanitizer_flags=()
if [ "$sanitizer" != none ]; then sanitizer_flags+=("-sanitize=$sanitizer"); fi
command=(swiftc -swift-version 6 -parse-as-library -Onone "${sanitizer_flags[@]}" -j 2
  -module-cache-path "$out/cache" -module-name LiquidQ1T32B
  "${sources[@]}" "$tools/SourceParser.swift" "$tools/Framing.swift"
  "$tools/PrimaryExpression.swift" "$tools/FrameTape.swift" "$tools/DirectAssembly.swift"
  "$tools/Q1T32B/StoredWitnessProbe.swift" -o "$out/probe")
printf '%q ' "${command[@]}" > "$out/build.command"
printf '\n' >> "$out/build.command"
swift --version > "$out/swift-version.txt"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
