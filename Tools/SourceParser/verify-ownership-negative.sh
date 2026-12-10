#!/bin/bash
set -euo pipefail
root=$1
out=$2
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
for name in ForgedPayload SpanInjection UnsealedTape; do
  command=(swiftc -swift-version 6 -package-name Swift_Liquid -parse-as-library -typecheck -j 2 -module-cache-path "$out/cache" -module-name OwnershipNegative "${sources[@]}" "$root/Tools/SourceParser/SourceParser.swift" "$root/Tools/SourceParser/Framing.swift" "$root/Tools/SourceParser/PrimaryExpression.swift" "${root}/Tools/SourceParser/FrameTape.swift" "$root/Tools/SourceParser/DirectAssembly.swift" "$root/Tools/SourceParser/OwnershipNegative/$name.swift")
  printf '%q ' "${command[@]}" > "$out/$name.command"
  printf '\n' >> "$out/$name.command"
  status_code=0
  "${command[@]}" > "$out/$name.stdout" 2> "$out/$name.stderr" || status_code=$?
  printf '%s\n' "$status_code" > "$out/$name.exit"
  if [[ "$status_code" == 0 ]]; then echo "unexpected successful compile: $name" >&2; exit 1; fi
  case "$name" in
    ForgedPayload) expected='initializer is inaccessible';;
    SpanInjection) expected="cannot convert value of type 'SPSourceSpan' to expected argument type 'SOOwnedPayload'";;
    UnsealedTape) expected='initializer is inaccessible';;
  esac
  if ! /usr/bin/grep -F "$expected" "$out/$name.stderr" > /dev/null; then echo "wrong diagnostic: $name" >&2; exit 1; fi
done
