#!/usr/bin/env python3
"""Insert qualification-only operation counters into an isolated source shadow."""
from pathlib import Path
import sys
root=Path(sys.argv[1])
p=root/'Tools/SourceParser/SourceParser.swift';s=p.read_text()
def replace(old,new):
 global s
 n=s.count(old)
 if n!=1: raise SystemExit(f'anchor count {n}: {old[:80]!r}')
 s=s.replace(old,new,1)
replace('        for byte in text.utf8 {\n            if charged == 0 {','        for byte in text.utf8 {\n            StructuralCounters.shared.add("source-index-byte-visits")\n            if charged == 0 {')
replace('    func span(_ lower: Int, _ upper: Int) -> SPSourceSpan? {\n        guard','    func span(_ lower: Int, _ upper: Int) -> SPSourceSpan? {\n        StructuralCounters.shared.add("span-validation-calls")\n        guard')
replace('    func value(_ range: Range<Int>) -> InlineString {\n        InlineString(', '    func value(_ range: Range<Int>) -> InlineString {\n        StructuralCounters.shared.add("value-decode-calls")\n        StructuralCounters.shared.add("value-decode-bytes", range.count)\n        return InlineString(')
p.write_text(s)
p=root/'Tools/SourceParser/Framing.swift';s=p.read_text()
def frame_replace(old,new):
 global s
 n=s.count(old)
 if n!=1: raise SystemExit(f'framing anchor count {n}: {old[:80]!r}')
 s=s.replace(old,new,1)
frame_replace('                repeat {\n                    try budget.step(.framing)\n                    try cursor.advance()','                repeat {\n                    StructuralCounters.shared.add("text-framing-byte-visits")\n                    try budget.step(.framing)\n                    try cursor.advance()')
frame_replace('    private mutating func reserve() throws -> Int {\n        try budget.step(.framing)','    private mutating func reserve() throws -> Int {\n        StructuralCounters.shared.add("frames-reserved")\n        try budget.step(.framing)')
frame_replace('    private func pair(_ i: Int, _ a: UInt8, _ b: UInt8, before end: Int? = nil) -> Bool {\n        let limit', '    private func pair(_ i: Int, _ a: UInt8, _ b: UInt8, before end: Int? = nil) -> Bool {\n        StructuralCounters.shared.add("marker-pair-calls")\n        let limit')
frame_replace('        for entry in ledger {\n            try budget.step(.validation)','        for entry in ledger {\n            StructuralCounters.shared.add("frame-validation-visits")\n            try budget.step(.validation)')
p.write_text(s)
