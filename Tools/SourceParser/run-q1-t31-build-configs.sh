#!/bin/bash
# Uninstrumented Debug and Release admitted-depth controls.
set -euo pipefail
root=$1
out=$2
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
tools="$root/Tools/SourceParser"
for config in debug release; do
  dir="$out/$config"
  mkdir -p "$dir/cache"
  opt=(-Onone)
  if [ "$config" = release ]; then opt=(-O); fi
  command=(swiftc -swift-version 6 -parse-as-library "${opt[@]}" -j 2
    -module-cache-path "$dir/cache" -module-name LiquidExperiment
    "${sources[@]}" "$tools/SourceParser.swift" "$tools/Framing.swift"
    "$tools/PrimaryExpression.swift" "$tools/FrameTape.swift" "$tools/DirectAssembly.swift"
    "$tools/Q1T31FullControlDepthProbe.swift" -o "$dir/probe")
  printf '%q ' "${command[@]}" > "$dir/build.command"
  printf '\n' >> "$dir/build.command"
  "${command[@]}" > "$dir/build.stdout" 2> "$dir/build.stderr"
  swift --version > "$dir/swift.txt"
  for depth in 40 41 42 126 127 128; do
    Q1_T30_DEPTH="$depth" "$dir/probe" expression-resources \
      > "$dir/depth-$depth.stdout" 2> "$dir/depth-$depth.stderr"
    printf '0\n' > "$dir/depth-$depth.exit"
  done
done
