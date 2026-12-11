#!/bin/bash
# Compile only the experimental executable. The package does not reference it.
set -euo pipefail
root=$1
tool=$2
out=$3
shift 3
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
command=(swiftc -swift-version 6 -parse-as-library -O -j 2 -module-cache-path "$out/cache"
  -module-name SourceParserExperiment "${sources[@]}"
  "$tool/SourceParser.swift" "$tool/Framing.swift" "$tool/PrimaryExpression.swift" "$tool/SourceParserProbe.swift" -o "$out/probe" "$@")
printf '%q ' "${command[@]}" > "$out/build-command.txt"
printf '\n' >> "$out/build-command.txt"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
