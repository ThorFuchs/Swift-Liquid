#!/usr/bin/env python3
"""Add test-only gates to an audit-pinned, disposable shadow; never a checkout."""
import hashlib,json,subprocess,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
if (root/'.git').exists():raise SystemExit('refusing git checkout')
audit=Path(__file__).resolve().parents[1]/'ParserResourceAudit/instrument.py'
subprocess.run([sys.executable,'-B',str(audit),str(root)],check=True)
files={}
def add(rel, old, new):
 p=root/rel;s=p.read_text();n=s.count(old)
 if n!=1:raise SystemExit(f'{rel}: expected one gate anchor, saw {n}')
 p.write_text(s.replace(old,new))
 files[rel]=hashlib.sha256(p.read_bytes()).hexdigest()
add('Sources/Liquid/Support/TemplateValidation.swift',
 '        expressions.append(contentsOf: children.map { ($0, depth + 1) })\n    }\n}',
 '        expressions.append(contentsOf: children.map { ($0, depth + 1) })\n    }\n    ParserAuditProbe.shared.hit("validation_final")\n}')
add('Sources/Liquid/Syntax/Parser.swift',
 '        let nestedTokens: [Token]\n        do {\n            nestedTokens = try Lexer(rewrittenTemplate, syntaxMode: syntaxMode, extensionProfile: extensionProfile).tokenize()\n        } catch {\n',
 '        let nestedTokens: [Token]\n        do {\n            ParserAuditProbe.shared.hit("nested_lexer_entry")\n            if ParserAuditProbe.shared.syntheticNestedCheckEnabled() { try Task.checkCancellation() }\n            nestedTokens = try Lexer(rewrittenTemplate, syntaxMode: syntaxMode, extensionProfile: extensionProfile).tokenize()\n        } catch {\n            ParserAuditProbe.shared.hit("nested_lexer_catch")\n            if error is CancellationError { ParserAuditProbe.shared.hit("nested_catch_cancellation") }\n')
(root/'c2a-instrumentation.json').write_text(json.dumps(files,indent=2)+'\n')
print(json.dumps(files,indent=2))
