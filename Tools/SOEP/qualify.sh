#!/bin/bash
# Standalone toolchain qualification; no dependency or production target changes.
set -euo pipefail
src=$1;out=$2;mkdir -p "$out"
swift --version > "$out/swift-version.txt"
swiftc -print-target-info > "$out/target-info.json"
uname -a > "$out/uname.txt"
for case in EscapingSpan EscapingUTF8Span BorrowAcrossMutation OverlappingBorrow UseAfterConsume NoncopyableArray UniqueBorrowMutation UniqueCopy;do
 code=0;swiftc -swift-version 6 -module-name SOEPProbe -module-cache-path "$out/cache" -emit-object "$src/Tools/SOEP/Negative/$case.swift" -o "$out/$case.o" > "$out/$case.stdout" 2> "$out/$case.stderr" || code=$?
 printf '%s\n' "$code" > "$out/$case.exit";test "$code" != 0
 case "$case" in
 EscapingSpan|EscapingUTF8Span) grep -q 'cannot return a ~Escapable result' "$out/$case.stderr";;
 BorrowAcrossMutation|UniqueBorrowMutation) grep -q 'overlapping accesses' "$out/$case.stderr";;
 OverlappingBorrow) grep -q 'not allowed to alias' "$out/$case.stderr";;
 UseAfterConsume|UniqueCopy) grep -Eq 'used after consume|consumed more than once' "$out/$case.stderr";;
 NoncopyableArray) grep -q "does not conform to protocol 'Copyable'" "$out/$case.stderr";;
 esac
done
for f in ArraySpan RawSpan UTF8Span InlineArray UniqueArray InlineCopy;do
 swiftc -swift-version 6 -module-name SOEPProbe -module-cache-path "$out/cache" -typecheck "$src/Tools/SOEP/Discovery/$f.swift" > "$out/$f.stdout" 2> "$out/$f.stderr"
done
for f in Containers RigidArrayContainers;do
 code=0;swiftc -swift-version 6 -module-name SOEPProbe -module-cache-path "$out/cache" -typecheck "$src/Tools/SOEP/Discovery/$f.swift" > "$out/$f.stdout" 2> "$out/$f.stderr" || code=$?
 printf '%s\n' "$code" > "$out/$f.exit"
done
swiftc -swift-version 6 -parse-as-library -O -module-name SOEPProbe -module-cache-path "$out/cache" "$src/Tools/SOEP/PrimitiveFunctional.swift" -o "$out/functional" > "$out/functional.build.stdout" 2> "$out/functional.build.stderr"
"$out/functional" > "$out/functional.json" 2> "$out/functional.stderr"
swiftc -swift-version 6 -parse-as-library -O -module-name SOEPProbe -module-cache-path "$out/cache" "$src/Tools/SOEP/PrimitiveBench.swift" -o "$out/primitive" > "$out/primitive.build.stdout" 2> "$out/primitive.build.stderr"
sources=();while IFS= read -r f;do sources+=("$f");done < <(find "$src/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
swiftc -swift-version 6 -parse-as-library -O -j 2 -module-name SOEPAST -module-cache-path "$out/cache" "${sources[@]}" "$src/Tools/SOEP/ASTBodyBench.swift" -o "$out/ast" > "$out/ast.build.stdout" 2> "$out/ast.build.stderr"
"$out/ast" direct 32 2 > "$out/ast-smoke.json" 2> "$out/ast-smoke.stderr"
