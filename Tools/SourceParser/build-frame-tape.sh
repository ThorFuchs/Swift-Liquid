#!/bin/bash
set -euo pipefail
root=$1
out=$2
control="${3:-FrameTapeControls}"
case "$control" in
  FrameTapeControls|LeafGrammarControls|MixedBlockControls|CaseIterationControls|CompositionGrammarControls|SystemProfileControls|AssignmentGrammarControls|AssignmentRHSControls|OutputCaptureControls|FilterGrammarControls|LookupGrammarControls|FilterLexicalControls|NativeDiagnosticOriginControls|NativeASTValidationControls|FilterNameAdmissionControls|ResidualGrammarControls) ;;
  *) echo "unknown source-parser development control: $control" >&2; exit 2 ;;
esac
mkdir -p "$out"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find "$root/Sources/Liquid" -name '*.swift' -print | LC_ALL=C sort)
command=(swiftc -swift-version 6 -package-name Swift_Liquid -parse-as-library -O -j 2 -module-cache-path "$out/cache" -module-name "$control" "${sources[@]}" "$root/Tools/SourceParser/SourceParser.swift" "$root/Tools/SourceParser/Framing.swift" "$root/Tools/SourceParser/PrimaryExpression.swift" "$root/Tools/SourceParser/FrameTape.swift" "$root/Tools/SourceParser/DirectAssembly.swift" "$root/Tools/SourceParser/$control.swift" -o "$out/controls")
printf '%q ' "${command[@]}" > "$out/build-command.txt"
printf '\n' >> "$out/build-command.txt"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
