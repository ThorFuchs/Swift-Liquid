#!/usr/bin/env python3
"""Instrument a disposable source shadow for S3.1; never edits candidate source."""
import argparse
from pathlib import Path

p=argparse.ArgumentParser()
p.add_argument("root",type=Path)
p.add_argument("--profile",choices=("red","green"),required=True)
a=p.parse_args()
direct=a.root/"Tools/SourceParser/DirectAssembly.swift"
source=a.root/"Tools/SourceParser/SourceParser.swift"
def once(path,old,new):
    text=path.read_text()
    assert text.count(old)==1,(str(path),old,text.count(old))
    path.write_text(text.replace(old,new,1))
if a.profile=="red":
    once(direct,"var budget = SPBudget(bytes: text.utf8.count, ceiling: workCeiling, checkpoint: checkpoint)\n        tape = try SOFrameTape.nativeFraming", "var budget = SPBudget(bytes: S31Audit.shared.unrestrictedCount(text), ceiling: workCeiling, checkpoint: checkpoint)\n        tape = try SOFrameTape.nativeFraming")
    once(source,"        let count = text.utf8.count\n        guard count <= limits.sourceBytes", "        let count = S31Audit.shared.unrestrictedCount(text)\n        guard count <= limits.sourceBytes")
else:
    once(source,"        for _ in text.utf8 {\n            if count == limit", "        for _ in text.utf8 {\n            S31Audit.shared.byte()\n            if count == limit")
    once(source,"        if let count = text.utf8.withContiguousStorageIfAvailable({ $0.count }) {", "        if let count = (S31Audit.shared.forceSlow() ? nil : text.utf8.withContiguousStorageIfAvailable({ S31Audit.shared.fast(); return $0.count })) {")
