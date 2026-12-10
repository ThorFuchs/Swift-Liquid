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
command=(swiftc -swift-version 6 -package-name Swift_Liquid -D SWIFT_LIQUID_STANDALONE_ORACLE -parse-as-library -O -j 2 -module-cache-path "$out/cache" -module-name "$control" "${sources[@]}" "$root/Tests/LiquidTests/HistoricalOracle/Lexer.swift" "$root/Tests/LiquidTests/HistoricalOracle/Parser.swift" "$root/Tools/SourceParser/HistoricalTemplateOracle.swift" "$root/Tools/SourceParser/$control.swift" -o "$out/controls")
printf '%q ' "${command[@]}" > "$out/build-command.txt"
printf '\n' >> "$out/build-command.txt"
"${command[@]}" > "$out/build.stdout" 2> "$out/build.stderr"
