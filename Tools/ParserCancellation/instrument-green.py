#!/usr/bin/env python3
"""Instrument a disposable GREEN shadow, never a checkout."""
import hashlib,json,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
if (root/'.git').exists(): raise SystemExit('refusing to modify a git checkout')
manifest={}
pins={
 "Sources/Liquid/Syntax/Lexer.swift":"b8fb86e60c502350487ce5e135c391c745bb280535c6c66afdfe6bbf2be6d4a8",
 "Sources/Liquid/Syntax/Parser.swift":"5708d340332d2390fe6d13c57c0b18f2809114f2866becb23c269e95cb23fcce",
 "Sources/Liquid/Support/TemplateValidation.swift":"f3db301f8894aec25eff45bf1680876c556a1b0f167cd87dbf0d47181ca598a2",
 "Sources/Liquid/LiquidTemplate.swift":"ecbd21904ff8ef7938fb8ae975932476b5ed32c81dfbac5766862570ad15e9bb",
 "Sources/Liquid/LiquidEngine.swift":"885278bf21b79015fee3c2a9036d5693336baa511e93ba7a8b3de182c176fd00",
 "Sources/Liquid/LiquidTemplateInspection.swift":"40edb47ad36f037d3bd10dbbc73fc5afa6e225519439e28339fd4485978418b0",
 "Sources/Liquid/LiquidDependencyInspection.swift":"1b00d08c6860d144cc516afcb8bc0df088854b304da61a032c12b8299a13876c",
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

# Add only test gates around the new required checkpoints and nested catch.
def add(rel,old,new):
 p=root/rel; data=p.read_text()
 if rel not in manifest: manifest[rel]={"originalSHA256":hashlib.sha256(data.encode()).hexdigest()}
 if data.count(old)!=1: raise SystemExit(f"{rel}: changed gate anchor ({data.count(old)})")
 p.write_text(data.replace(old,new))
 manifest[rel]["instrumentedSHA256"]=hashlib.sha256(p.read_bytes()).hexdigest()
add('Sources/Liquid/Support/TemplateValidation.swift',
 '    try Task.checkCancellation()\n}\n',
 '    ParserAuditProbe.shared.hit("validation_final")\n    try Task.checkCancellation()\n}\n')
add('Sources/Liquid/LiquidTemplate.swift',
 '            ParserAuditProbe.shared.hit("before_template_return")\n            try Task.checkCancellation()\n',
 '            ParserAuditProbe.shared.hit("before_template_return")\n            try Task.checkCancellation()\n            ParserAuditProbe.shared.hit("after_final_checkpoint")\n')
add('Sources/Liquid/Syntax/Parser.swift',
 '        let nestedTokens: [Token]\n        do {\n            nestedTokens = try Lexer(rewrittenTemplate, syntaxMode: syntaxMode, extensionProfile: extensionProfile).tokenize()\n        } catch let error as CancellationError {\n',
 '        let nestedTokens: [Token]\n        do {\n            ParserAuditProbe.shared.hit("nested_lexer_entry")\n            if ParserAuditProbe.shared.syntheticNestedCheckEnabled() { try Task.checkCancellation() }\n            nestedTokens = try Lexer(rewrittenTemplate, syntaxMode: syntaxMode, extensionProfile: extensionProfile).tokenize()\n        } catch let error as CancellationError {\n            ParserAuditProbe.shared.hit("nested_lexer_catch")\n            ParserAuditProbe.shared.hit("nested_catch_cancellation")\n')
add('Sources/Liquid/Syntax/Parser.swift',
 '        } catch {\n            throw ParserError.unsupportedFeature("Lexer error in liquid tag body: \\(error)")\n',
 '        } catch {\n            ParserAuditProbe.shared.hit("nested_lexer_catch")\n            throw ParserError.unsupportedFeature("Lexer error in liquid tag body: \\(error)")\n')
add('Sources/Liquid/LiquidTemplateInspection.swift',
 '    try Task.checkCancellation()\n    return result\n}',
 '    ParserAuditProbe.shared.hit("inspect_before_final")\n    try Task.checkCancellation()\n    ParserAuditProbe.shared.hit("inspect_after_final")\n    return result\n}')
add('Sources/Liquid/LiquidDependencyInspection.swift',
 '        try Task.checkCancellation()\n        return .init(nodes: nodes, edges: edges, cycles: cycles)\n',
 '        ParserAuditProbe.shared.hit("dependency_before_final")\n        try Task.checkCancellation()\n        ParserAuditProbe.shared.hit("dependency_after_final")\n        return .init(nodes: nodes, edges: edges, cycles: cycles)\n')
add('Sources/Liquid/LiquidDependencyInspection.swift',
 '    try checkpoint(.publication)\n    return .init(nodes: nodes, edges: edges, cycles: cycles)\n',
 '    ParserAuditProbe.shared.hit("dependency_exact_before_final")\n    try checkpoint(.publication)\n    ParserAuditProbe.shared.hit("dependency_exact_after_final")\n    return .init(nodes: nodes, edges: edges, cycles: cycles)\n')
add('Sources/Liquid/LiquidEngine.swift',
 '            try Task.checkCancellation()\n            return (LiquidRenderResult(output: output, diagnostics: renderer.diagnostics), metrics)\n',
 '            ParserAuditProbe.shared.hit("render_before_final")\n            try Task.checkCancellation()\n            ParserAuditProbe.shared.hit("render_after_final")\n            return (LiquidRenderResult(output: output, diagnostics: renderer.diagnostics), metrics)\n')
add('Sources/Liquid/Syntax/Lexer.swift',
 '                while probe < end && bytes[probe].isWhitespaceByte {\n                    if probe & 255 == 0 { try Task.checkCancellation() }\n',
 '                while probe < end && bytes[probe].isWhitespaceByte {\n                    ParserAuditProbe.shared.hit("quote_probe")\n                    if probe & 255 == 0 { try Task.checkCancellation() }\n')
add('Sources/Liquid/Syntax/Lexer.swift',
 '                    while scan < end {\n                        if scan & 255 == 0 { try Task.checkCancellation() }\n',
 '                    while scan < end {\n                        ParserAuditProbe.shared.hit("quote_lookahead")\n                        if scan & 255 == 0 { try Task.checkCancellation() }\n')
(root/'c2a-green-instrumentation.json').write_text(json.dumps(manifest,indent=2)+'\n')
