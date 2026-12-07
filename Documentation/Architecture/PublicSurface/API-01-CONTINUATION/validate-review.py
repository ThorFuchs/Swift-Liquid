#!/usr/bin/env python3
import json, pathlib
root=pathlib.Path(__file__).parent
p=json.loads((root/'DECLARATION-REVIEW.json').read_text()); m=json.loads((root/'RENDER-CAPABILITY-MATRIX.json').read_text()); old=json.loads((root.parent/'PUBLIC-API-INVENTORY.json').read_text())
ids=[r['id'] for r in p['rows']]; assert len(ids)==len(set(ids)) and set(ids)=={r['id'] for r in old['rows']}
assert p['summary']['symbolCount']==len(ids) and p['summary']['publishedAndCandidate']==332 and p['summary']['developmentOnly']==50
assert all(r['classificationStatus']=='PROPOSAL_NOT_RATIFIED' and r['semanticCompatibility']=='NOT_ESTABLISHED' for r in p['rows'])
assert len(m['rows'])==80 and len({r['id'] for r in m['rows']})==80
for row in m['rows']:
 for field in ('source','stdout','stderr'): assert (root/row[field]).is_file(),row['id']
 text=(root/row['stderr']).read_text()
 assert (row['exitCode']==0)==(row['result']=='TYPECHECKS')
 if row['exitCode']!=0: assert 'error:' in text,row['id']
assert m['summary']=={'total':80,'typechecks':26,'rejected':54}
assert (root/'evidence/published-runtime-release.observations').read_bytes()==(root/'evidence/published-runtime-current.observations').read_bytes()
assert (root/'evidence/runtime-attempt2.exit').read_text().strip()=='exit=0'
print('PASS: 382 unique symbol records; 80 unique compiler probes, every source and receipt present; shared runtime observations identical; capability runtime probe passed.')
print('Review classifications are proposals; semantic compatibility remains unestablished.')
