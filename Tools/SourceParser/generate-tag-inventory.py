#!/usr/bin/env python3
"""Closed inventory derived from pinned Liquid 5.14.0 tags.rb and Swift AST."""
import json
from pathlib import Path
# name: category, header, branch/close, AST projection, migration
records={
 'if':('block','condition','elsif, else, endif','if','SP03.1'),
 'unless':('block','condition','elsif, else, endunless','unless or if with negated initial condition','SP03.1'),
 'case':('block','expression','when, else, endcase','case','SP03.2+'),
 'for':('block','variable in iterable; optional limit, offset and reversed','else, endfor','for','SP03.2+'),
 'tablerow':('block','variable in iterable; optional cols, limit, offset','endtablerow','tablerow','SP03.2+'),
 'capture':('block','assignment identifier','endcapture','capture','SP03.2+'),
 'ifchanged':('block','empty','endifchanged','ifchanged','SP03.2+'),
 'comment':('opaque-block','empty or comment markup','endcomment; nested structural comments','comment','SP01'),
 'raw':('opaque-block','empty','endraw; raw islands in comments','raw','SP01'),
 'doc':('opaque-block','empty','enddoc','comment','SP01'),
 '#':('inert','inline comment text','none','comment or inert liquid statement','SP01'),
 'liquid':('container','newline-separated standard statements','end of owned liquid body','liquid','SP01; block transitions SP03.1'),
 'assign':('statement','identifier = filtered expression','none','assign','SP02'),
 'echo':('statement','filtered expression','none','echo','SP02'),
 'increment':('statement','identifier','none','increment','SP03.2+'),
 'decrement':('statement','identifier','none','decrement','SP03.2+'),
 'cycle':('statement','optional group followed by value list','none','cycle','SP03.2+'),
 'break':('interrupt','empty','none','break','SP03.2+'),
 'continue':('interrupt','empty','none','continue','SP03.2+'),
 'include':('partial','template expression and optional bindings','none','include(isRender: false)','SP03.2+'),
 'render':('partial','template expression and optional bindings or for alias','none','include(isRender: true)','SP03.2+'),
}
branch={'elsif':'if or unless','else':'if, unless, for or case','endif':'if','endunless':'unless','when':'case','endcase':'case','endfor':'for','endtablerow':'tablerow','endcapture':'capture','endifchanged':'ifchanged','endcomment':'comment','endraw':'raw','enddoc':'doc'}
refs={'if':['specs/parser_errors/if.yml','specs/liquid_ruby/multiline_if.yml','specs/basics/boolean-chains.yml'],
 'unless':['specs/parser_errors/unless.yml'],'case':['specs/parser_errors/case.yml','specs/liquid_ruby/case_when_matching.yml'],
 'for':['specs/parser_errors/for.yml','specs/basics/for-loops.yml'],'tablerow':['specs/parser_errors/table_row.yml','specs/basics/tablerow.yml'],
 'comment':['specs/parser_errors/comment.yml'],'raw':['specs/parser_errors/raw.yml'],'doc':['specs/parser_errors/doc.yml'],
 'assign':['specs/parser_errors/assign.yml'],'echo':['specs/parser_errors/echo.yml'],'capture':['specs/parser_errors/capture.yml'],
 'cycle':['specs/parser_errors/cycle.yml','specs/basics/cycle.yml'],'include':['specs/parser_errors/include.yml','specs/basics/partials.yml'],
 'render':['specs/parser_errors/render.yml','specs/basics/partials.yml'],'liquid':['specs/parser_errors/liquid.yml','specs/liquid_ruby/liquid_tag.yml'],
 'increment':['specs/parser_errors/increment.yml'],'decrement':['specs/parser_errors/decrement.yml'],'#':['specs/parser_errors/inline_comment.yml']}
tests={'if':['Tests/LiquidTests/BlockRecoveryCompatibilityTests.swift','Tests/LiquidTests/ComparisonTokenDiagnosticTests.swift'],
 'unless':['Tests/LiquidTests/BlockRecoveryCompatibilityTests.swift','Tests/LiquidTests/RecoveredDiagnosticTests.swift'],
 'case':['Tests/LiquidTests/CaseReevaluationTests.swift','Tests/LiquidTests/LaxCaseMarkupTests.swift'],
 'for':['Tests/LiquidTests/LoopHeaderDiagnosticTests.swift','Tests/LiquidTests/LoopAttributeDiagnosticTests.swift'],
 'capture':['Tests/LiquidTests/CaptureScopeCompatibilityTests.swift'],
 'comment':['Tests/LiquidTests/CommentDelimiterCompatibilityTests.swift','Tests/LiquidTests/SourceOwnershipSecurityTests.swift'],
 'doc':['Tests/LiquidTests/DocDelimiterCompatibilityTests.swift'],'#':['Tests/LiquidTests/InlineCommentCompatibilityTests.swift'],
 'include':['Tests/LiquidTests/DynamicIncludeAccessTests.swift'],'render':['Tests/LiquidTests/ExactRegistryRenderingTests.swift'],
 'assign':['Tests/LiquidTests/AssignmentTargetTests.swift'],'tablerow':['Tests/LiquidTests/LoopHeaderDiagnosticTests.swift']}
runtime={'if':'Evaluate conditions in order and render only the first selected branch.',
 'unless':'Negate only the initial condition; subsequent elsif conditions retain their ordinary meaning.',
 'case':'Evaluate the case value and matching when branches, then optional else.',
 'for':'Iterate the admitted value with loop metadata and optional empty branch.',
 'tablerow':'Iterate with table-row metadata and emitted row/cell structure.',
 'capture':'Render the owned body into a named invocation-local variable.',
 'ifchanged':'Render the body only when its output differs from the prior value.',
 'comment':'Suppress the complete owned region and its executable contents.',
 'raw':'Emit the owned body as literal source.', 'doc':'Suppress the complete owned documentation region.',
 '#':'Suppress inline comment text.', 'liquid':'Execute admitted statement nodes in the original source-owned order.',
 'assign':'Evaluate the filtered expression and update the invocation scope.',
 'echo':'Evaluate the filtered expression and emit its output.',
 'increment':'Emit and advance the named invocation-local counter.',
 'decrement':'Decrement and emit the named invocation-local counter.',
 'cycle':'Select the next value for the invocation-owned cycle site.',
 'break':'Signal termination of the enclosing iteration.', 'continue':'Signal the next enclosing iteration.',
 'include':'Render an explicitly supplied partial with the include scope rules.',
 'render':'Render an explicitly supplied partial with isolated render scope.'}
items=[]
for name,(category,header,closers,ast,migration) in records.items():
 items.append({'name':name,'classification':'open-source-standard' if name!='liquid' else 'open-source-special-container',
  'lexicalRecognition':'exact UTF-8 directive name in a validated tag or liquid statement frame',
  'modes':['lax','strict','strict2'],'headerGrammar':header,'expressionProduction':header,
  'permittedBranchesAndClose':closers,'sourceOwnership':'opening header and body are original-source bounded spans; opaque contents remain inert' if category in ('block','opaque-block','container') else 'owned directive header; no implicit executable suffix',
  'astProjection':ast,'runtimeSemantics':runtime[name],
  'diagnosticsAndRecovery':'pinned parser mode and explicit recovery policy; no cross-frame search or conversion of operational failures',
  'inspectionAndDependencies':'existing AST inspection and dependency traversal; inert source has no executable roots',
  'resourceAndCancellation':'invocation-owned frame, expression and validation work; finite nesting and cooperative cancellation',
  'nativeTests':tests.get(name,['Tests/LiquidTests/LiquidSpecRegressionTests.swift']), 'referenceFixtures':refs.get(name,[]),
  'referenceImplementation':'liquid 5.14.0 lib/liquid/tags/'+{'#':'inline_comment','tablerow':'table_row','liquid':'../block_body'}.get(name,name)+'.rb',
  'migrationMilestone':migration,'experimentalStatus':'conditional candidate' if name in ('if','unless') else 'previously admitted' if migration in ('SP01','SP02') else 'not yet migrated'})
for name,owner in branch.items():
 items.append({'name':name,'classification':'contextual-directive','lexicalRecognition':'exact UTF-8 name; legal only in current owning frame',
 'modes':['lax','strict','strict2'],'headerGrammar':'condition' if name=='elsif' else 'case match expressions' if name=='when' else 'empty; else markup policy separately characterized',
 'expressionProduction':'condition' if name=='elsif' else 'case operands' if name=='when' else 'none',
 'permittedBranchesAndClose':'owner: '+owner,'sourceOwnership':'current owned block or opaque frame; no outward opener search',
 'astProjection':'transition within '+owner+'; not an independent AST node','runtimeSemantics':'determined by owning block and selected branch',
 'diagnosticsAndRecovery':'unexpected or mismatched directive rejected; mode-specific ignored markup characterized separately',
 'inspectionAndDependencies':'participates through owner AST only; discarded branch supplies no executable AST',
 'resourceAndCancellation':'charged transition and bounded frame work; cooperative cancellation',
 'nativeTests':['Tests/LiquidTests/BlockRecoveryCompatibilityTests.swift'],'referenceFixtures':refs.get(owner.split(' or ')[0],[]),
 'referenceImplementation':'liquid 5.14.0 owner tag and block_body.rb','migrationMilestone':'SP03.1' if name in ('elsif','else','endif','endunless') else 'SP03.2+ or opaque framing',
 'experimentalStatus':'conditional transitions only' if name in ('elsif','else','endif','endunless') else 'owner-specific migration pending or already opaque'})
for name in ('form','paginate','section','schema','layout','javascript','stylesheet'):
 items.append({'name':name,'classification':'shopify-storefront-extension-outside-portable-scope','lexicalRecognition':'not registered by pinned open-source standard tags','modes':[],'headerGrammar':'outside portable profile','expressionProduction':'outside portable profile','permittedBranchesAndClose':'outside portable profile','sourceOwnership':'no authority in this increment','astProjection':'none','runtimeSemantics':'not implemented by this increment','diagnosticsAndRecovery':'unsupported; not a qualified match','inspectionAndDependencies':'no implicit hosting capability','resourceAndCancellation':'not admitted','nativeTests':[],'referenceFixtures':[],'referenceImplementation':'not in pinned standard tag registry','migrationMilestone':'separate scope decision','experimentalStatus':'outside portable scope'})
assert len({x['name'] for x in items})==len(items)
out={'sources':{'documentation':['https://shopify.github.io/liquid/tags/control-flow/','https://shopify.github.io/liquid/tags/iteration/','https://shopify.github.io/liquid/tags/template/','https://shopify.github.io/liquid/tags/variable/'],'rubyRevision':'4e39ae4cc3da73921923c0669e0fc84a66b2f696','rubyRegistry':'lib/liquid/tags.rb','swiftAST':'Sources/Liquid/Syntax/ASTNode.swift'},'items':items}
Path('Documentation/Architecture/SourceParser/SP030-TAG-INVENTORY.json').write_text(json.dumps(out,indent=2,ensure_ascii=False)+'\n')
