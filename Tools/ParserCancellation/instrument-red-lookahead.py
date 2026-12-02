#!/usr/bin/env python3
"""Add only lookahead work gates to an already audit-instrumented RED shadow."""
import hashlib,sys
from pathlib import Path
r=Path(sys.argv[1]).resolve();p=r/'Sources/Liquid/Syntax/Lexer.swift'
if (r/'.git').exists():raise SystemExit('refusing checkout')
s=p.read_text();oldhash=hashlib.sha256(s.encode()).hexdigest()
if oldhash!='16f602ee85171b2afa70648df11953c88ed28359cab0ac13eab671abe39059bf':raise SystemExit('unexpected RED shadow lexer')
a='                while probe < end && bytes[probe].isWhitespaceByte { probe += 1 }\n'
b='                while probe < end && bytes[probe].isWhitespaceByte {\n                    ParserAuditProbe.shared.hit("quote_probe")\n                    probe += 1\n                }\n'
if s.count(a)!=1:raise SystemExit('changed probe anchor')
s=s.replace(a,b)
a='                    var scan = probe\n                    while scan < end {\n';b=a+'                        ParserAuditProbe.shared.hit("quote_lookahead")\n'
if s.count(a)!=1:raise SystemExit('changed lookahead anchor')
s=s.replace(a,b);p.write_text(s)
print('baseline instrumented',oldhash,'lookahead instrumented',hashlib.sha256(s.encode()).hexdigest())
