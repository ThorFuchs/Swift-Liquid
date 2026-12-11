#!/usr/bin/env python3
"""Validate authored comparisons while retaining every raw reference result."""
import collections, json, sys
from pathlib import Path
if len(sys.argv)!=7:raise SystemExit('usage: compare-adjacent.py fixtures baseline candidate ruby ruby-ast output')
fixtures,baseline,candidate,ruby,ruby_ast,output=map(Path,sys.argv[1:])
def rows(path):
 data=json.loads(path.read_text());data=data.get('rows',data) if isinstance(data,dict) else data
 result={r['id']:r for r in data}
 if len(result)!=len(data):raise ValueError('duplicate identity '+str(path))
 return result
f,b,c,r,a=map(rows,(fixtures,baseline,candidate,ruby,ruby_ast))
assert set(f)==set(b)==set(c)==set(r)==set(a) and len(f)==168
entries=[];groups=collections.defaultdict(list);semantic_diffs=0;render_diffs=0
for identity in sorted(f):
 fix,old,new,ref,ref_ast=(x[identity] for x in (f,b,c,r,a))
 assert new['outcome']=='output' and new['bytes']==fix['expectedBytes'] and new['calls']==fix['expectedCalls'] and new['trace']==fix['trace']
 parts=identity.split('/');groups[tuple(parts[:3]+parts[4:])].append(new['ast'])
 assert ref.get('outputBytes')==ref_ast['outputBytes']
 changed=ref_ast['operator'] is None
 different=ref['outcome']!='output' or ref['outputBytes']!=new['bytes']
 semantic_diffs+=changed;render_diffs+=different
 entries.append({'id':identity,'sourceBytes':fix['sourceBytes'],'mode':fix['mode'],'expectedBytes':fix['expectedBytes'],
   'baseline':old,'candidate':new,'ruby':ref,'rubyAST':ref_ast,'referenceASTDifference':changed,'referenceOutputDifference':different,
   'disposition':'proposed-portable-symbolic-grammar' if changed else 'comparison-reference-agrees'})
assert len(groups)==42 and all(len(x)==4 and all(z==x[0] for z in x) for x in groups.values())
assert semantic_diffs==28 and render_diffs==14
output.write_text(json.dumps({'rows':entries,'summary':{'identities':len(entries),'astWhitespaceGroups':len(groups),'rubyASTDifferences':semantic_diffs,'rubyOutputDifferences':render_diffs}},indent=2)+'\n')
print('168 identities; 42 identical-ast groups; Ruby semantic differences 28, rendered-byte differences 14')
