#!/usr/bin/env python3
"""Guard the qualified native admission path against unrestricted recounting.

This structural control supplements, but does not replace, source review or
the separately instrumented bounded-iteration and cancellation controls.
"""
import argparse
from pathlib import Path

p=argparse.ArgumentParser()
p.add_argument("root",type=Path)
a=p.parse_args()
direct=(a.root/"Tools/SourceParser/DirectAssembly.swift").read_text()
source=(a.root/"Tools/SourceParser/SourceParser.swift").read_text()
tape=(a.root/"Tools/SourceParser/FrameTape.swift").read_text()
invocation=direct.split("struct SONativeInvocation:",1)[1].split("extension SPParser",1)[0]
admission=source.split("struct SONativeSourceAdmission",1)[1].split("struct SPBoundedCursor",1)[0]
framing=tape.split("static func nativeFraming(",1)[1].split("    var frameCount:",1)[0]
assert "utf8.count" not in invocation
assert "utf8.count" not in admission
assert "text.utf8.count" not in framing
assert invocation.count("SONativeSourceAdmission.admit(")==1
assert "SPBudget(bytes: admission.byteCount" in invocation
assert "SONativeCursor(admission," in framing
assert "let count = admission.byteCount" in admission
print("native admission reuses the bounded count; unrestricted source recounting absent")
