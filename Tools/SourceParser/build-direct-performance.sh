#!/bin/bash
set -euo pipefail
root=$1
out=$2
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
command=(swiftc -swift-version 6 -parse-as-library -O -j 2 -module-cache-path "$out/cache" -module-name FrameTapeControls "${sources[@]}" "$root/Tools/SourceParser/SourceParser.swift" "$root/Tools/SourceParser/Framing.swift" "$root/Tools/SourceParser/PrimaryExpression.swift" "$root/Tools/SourceParser/FrameTape.swift" "$root/Tools/SourceParser/DirectAssembly.swift" "$root/Tools/SourceParser/DirectBlockPerformance.swift" -o "$out/probe")
printf '%q ' "${command[@]}" > "$out/build-command.txt"
printf '\n' >> "$out/build-command.txt"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
