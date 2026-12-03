#!/bin/bash
# Compile-only deployment-availability probes; no simulator or device execution.
set -u
src=$1;out=$2;mkdir -p "$out"
for spec in 'macosx:arm64-apple-macosx14.0' 'iphoneos:arm64-apple-ios17.0' 'appletvos:arm64-apple-tvos17.0' 'watchos:arm64_32-apple-watchos10.0' 'xros:arm64-apple-xros1.0';do
 sdk=${spec%%:*};target=${spec#*:};sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path 2> "$out/$sdk.sdk.stderr") || { printf 'sdk-error\n' > "$out/$sdk.sdk.exit";continue; }
 printf '%s\n' "$sdkpath" > "$out/$sdk.sdk.path"
 for feature in AvailabilityBridge AvailabilityUnique SpanParameter RawParameter ArraySpan RawSpan UTF8Span InlineArray UniqueArray Containers RigidArrayContainers;do
  code=0;swiftc -swift-version 6 -module-name SOEPProbe -target "$target" -sdk "$sdkpath" -module-cache-path "$out/cache-$sdk" -typecheck "$src/Tools/SOEP/Discovery/$feature.swift" > "$out/$sdk-$feature.stdout" 2> "$out/$sdk-$feature.stderr" || code=$?
  printf '%s\n' "$code" > "$out/$sdk-$feature.exit"
 done
done
