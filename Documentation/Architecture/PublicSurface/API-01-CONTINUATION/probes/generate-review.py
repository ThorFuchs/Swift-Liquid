import json, hashlib, difflib, collections
from pathlib import Path
work=Path('/Users/thorfuchs/.codex/worktrees/api01-durable/Swift-Liquid'); release=Path('/private/tmp/api01-release'); root=Path('/private/tmp/api01-continuation'); out=root/'deliverables'; base=work/'Documentation/Architecture/PublicSurface'; I=json.loads((base/'PUBLIC-API-INVENTORY.json').read_text())

def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
rels={}
for version in ('release','current'):
 d=collections.defaultdict(list)
 for r in I['relationships'][version]:
  if r['kind']=='conformsTo':d[r['source']].append({'target':r['target'],'name':r.get('targetFallback')})
 rels[version]=d
rows=[];changed=set()
for row in I['rows']:
 p=row['published']; c=row['development']; src=c or p
 where=src['source']; owner=src['ownerAndName']; kind=src['kind']; code=src['declaration']
 source_evidence={'published':p['source'] if p else None,'candidate':c['source'] if c else None}
 if p and c and p['source'] and c['source']:
  pp=release/p['source']['path'];cp=work/c['source']['path']; ph=sha(pp);ch=sha(cp)
  file_status='IDENTICAL_FILE' if ph==ch else 'CHANGED_FILE'
  if ph!=ch:changed.add(c['source']['path'])
  source_evidence.update({'publishedFileSHA256':ph,'candidateFileSHA256':ch,'fileComparison':file_status})
 elif p and c: source_evidence['fileComparison']='COMPILER_LOCATION_UNAVAILABLE'
 else: source_evidence['fileComparison']='DEVELOPMENT_ONLY' if c else 'PUBLISHED_ONLY'
 comparison={}
 if p and c:
  for field in ('declaration','compilerAvailability','genericConstraints','functionSignature','docComment'):
   comparison[field]='EQUAL' if p[field]==c[field] else 'DIFFERENT'
  classification='RETAINED_AS_CONVENIENCE_PROPOSED' if owner.startswith('LiquidEngine.render') else 'RETAINED_UNCHANGED_PROPOSED'
  migration='No change is proposed to this declaration; source and behavioral compatibility remain subject to the risks and evidence noted.'
 else:
  classification='DEVELOPMENT_ONLY_RETAIN_PROPOSED' if c else 'PUBLISHED_ONLY_REQUIRES_DECISION'
  migration='No 2.0 declaration with this exact compiler identifier; introduction is subject to candidate qualification and 3.0 ratification.' if c else 'Published symbol missing from candidate graph; decision required.'
 doc=src['docComment']
 if doc: purpose=doc.split('\n')[0]
 elif 'SYNTHESIZED' in row['id']: purpose='Compiler-synthesized member; semantics follow its owning type and conformance.'
 else: purpose='Compiler-emitted declaration; direct semantic review required.'
 risk=('Shared implementation file is byte-identical; indirect runtime dependencies and behavior may still differ.' if source_evidence['fileComparison']=='IDENTICAL_FILE' else 'Source file changed; review relevant implementation and transitive dependencies before asserting semantic equivalence.' if source_evidence['fileComparison']=='CHANGED_FILE' else 'No declaration location emitted; review owning type and synthesis behavior.' if p and c else 'New development declaration is not established by the published 2.0 graph.')
 rows.append({'id':row['id'],'ownerAndName':owner,'kind':kind,'declaration':code,'purpose':purpose,'documentedContract':doc,'sourceEvidence':source_evidence,'compilerMetadataComparison':comparison,'candidateConformances':rels['current'].get(row['id'],[]),'publishedConformances':rels['release'].get(row['id'],[]),'classification':classification,'classificationStatus':'PROPOSAL_NOT_RATIFIED','migration':migration,'sourceCompatibility':'MATCHING_COMPILER_SYMBOL_AND_SIGNATURE_NOT_EXHAUSTIVE' if p and c else 'NOT_IN_PUBLISHED_GRAPH' if c else 'NOT_IN_CANDIDATE_GRAPH','semanticCompatibility':'NOT_ESTABLISHED','semanticRisk':risk,'availability':'Compiler graphs are macOS ARM64 only; Package.swift declares macOS 14, iOS 17, tvOS 17, watchOS 10 and visionOS 1. No platform execution inference.','defaultsAndConcurrency':'Inspect declaration, functionSignature and graph relationships; default behavior and Sendable implications require executable contract review.'})
for path in sorted(changed):
 pp=release/path; cp=work/path
 diff=list(difflib.unified_diff(pp.read_text().splitlines(True),cp.read_text().splitlines(True),fromfile='2.0.0/'+path,tofile='f649/'+path))
 (out/'evidence'/(Path(path).name+'.diff')).write_text(''.join(diff))
summary={'symbolCount':len(rows),'publishedAndCandidate':sum(bool(r['published']) and bool(r['development']) for r in I['rows']),'developmentOnly':sum(not r['published'] and bool(r['development']) for r in I['rows']),'publishedOnly':sum(bool(r['published']) and not r['development'] for r in I['rows']),'samePublishedSignature':sum(x['compilerMetadataComparison'].get('declaration')=='EQUAL' for x in rows),'fileComparisons':dict(collections.Counter(x['sourceEvidence']['fileComparison'] for x in rows)),'semanticCompatibilityEstablished':0,'classificationsAreProposed':True}
review={'schema':'swift-liquid-api01-declaration-review/v1','status':'COMPILER_AND_SOURCE_FILE_REVIEW_COMPLETE_BEHAVIORAL_REVIEW_OPEN','publishedCommit':'390016a96a64a558bdc7844a0a456bf601156307','publishedTree':'6c78358181e62aced96109870e2f09b11ed1be01','candidateCommit':'f649c43f9897a360fa484a7bbc3fc1c979f21649','candidateTree':'889f3cb6a6611d3821038dbbc94f6f66c01f7775','scope':'Per compiler-emitted symbol; this is a proposed migration classification and does not prove semantic compatibility or authorize a public API change.','summary':summary,'rows':rows}
(out/'DECLARATION-REVIEW.json').write_text(json.dumps(review,indent=2,ensure_ascii=False)+'\n')
print(json.dumps(summary,indent=2))
