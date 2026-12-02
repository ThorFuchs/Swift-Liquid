#!/usr/bin/env python3
"""Instrument a disposable git-archive shadow, never the audited production tree."""
import hashlib,json,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
if (root/'.git').exists(): raise SystemExit('refusing to modify a git checkout')
manifest={}
pins={
 "Sources/Liquid/Syntax/Lexer.swift":"245b2f062a2beeaa4a9692e29d9b7b90a41df5055a7be644595829ccece59bc0",
 "Sources/Liquid/Syntax/Parser.swift":"ce9a0ed47f3bd66c28a850c0d3ac25e614ca5d6931d31f34c033cd1d1408ebd1",
 "Sources/Liquid/Support/TemplateValidation.swift":"fb7f7d8116ca5e592018582d8d0a58eef834f9a279f4fc9169462036eabe33b7",
 "Sources/Liquid/LiquidTemplate.swift":"72711a0691bcbc2cc5365333c1c3eb0dbacb35b80e35c3f0db971179ab8b2936",
}
for rel, expected in pins.items():
 actual=hashlib.sha256((root/rel).read_bytes()).hexdigest()
 if actual!=expected: raise SystemExit(f"refusing changed source {rel}: {actual}")
def edit(rel, sections):
 p=root/rel; original=p.read_text(); data=original
 for start,end,replacements in sections:
  a=data.index(start); b=data.index(end,a+len(start)); part=data[a:b]
  for old,new,expected in replacements:
   count=part.count(old)
   if count!=expected: raise SystemExit(f'{rel} {start}: expected {expected}, found {count}: {old!r}')
   part=part.replace(old,new)
  data=data[:a]+part+data[b:]
 p.write_text(data)
 manifest[rel]={'originalSHA256':hashlib.sha256(original.encode()).hexdigest(),'instrumentedSHA256':hashlib.sha256(data.encode()).hexdigest()}
def hook(marker,label,weight='1'):
 marker='\n'+marker
 return (marker,marker+'\n            ParserAuditProbe.shared.hit("'+label+'", weight: '+weight+')',1)
lex='Sources/Liquid/Syntax/Lexer.swift'
sections=[
 ('    private func skipCommentBlock(', '    private func skipRawBlock(', [('                let remaining = String(decoding: bytes[byteIndex...], as: UTF8.self)','                ParserAuditProbe.shared.hit("comment_suffix_bytes", weight: end - byteIndex)\n                let remaining = String(decoding: bytes[byteIndex...], as: UTF8.self)',1)]),
 ('    private func skipRawBlock(', '    private func isLaxTerminalOutputSuffix(', [hook('        while byteIndex < end {','raw_scan')]),
 ('    private func tokenizeVariable(', '    private func tokenizeTag(', [hook('        while byteIndex < end {','variable_scan')]),
 ('    private func tokenizeSimpleStringContent(', '    private func tokenizeNumber(', [hook('        while index < end {','quoted_scan')]),
 ('    private func tokenizeIdentifier(', '    private func commonKeywordTokenType(', [hook('        while index < end {','identifier_scan')]),
 ('    private func skipWhitespace()', '    private func makeString(', [hook('        while index < end {','whitespace_scan'),('                while index < end {','                while index < end {\n                    ParserAuditProbe.shared.hit("whitespace_inner")',1)]),
 ('    private func tokenizeText(', '    private func tokenizeString(', [hook('        while index < end {','text_scan')]),
]
edit(lex,sections)
edit('Sources/Liquid/Syntax/Parser.swift',[('    private func advance() -> Token {','    private func makeNodeBuffer()', [('    private func advance() -> Token {','    private func advance() -> Token {\n        ParserAuditProbe.shared.hit("parser_advance")',1)]),('    private func expectedTokenOrigin(', '    private func parseNode()', [('    private func expectedTokenOrigin(_ got: TokenType) throws -> DiagnosticOriginResolution {','    private func expectedTokenOrigin(_ got: TokenType) throws -> DiagnosticOriginResolution {\n        ParserAuditProbe.shared.hit("diagnostic_reconstruction")',1)])])
edit('Sources/Liquid/Support/TemplateValidation.swift',[('internal func validateTemplate(', '\n}', [('    while let (expression, depth) = expressions.popLast() {','    while let (expression, depth) = expressions.popLast() {\n        ParserAuditProbe.shared.hit("validation_expression")',1)])])
edit('Sources/Liquid/LiquidTemplate.swift',[('    public init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,\n                extensionProfile:', '\n    }\n}', [('            try validateTemplate(ast, limits: limits)','            try validateTemplate(ast, limits: limits)\n            ParserAuditProbe.shared.hit("before_template_return")',1)])])
(root/'audit-instrumentation.json').write_text(json.dumps(manifest,indent=2)+'\n')
print(json.dumps(manifest,indent=2))
