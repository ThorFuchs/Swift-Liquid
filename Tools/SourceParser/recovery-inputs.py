#!/usr/bin/env python3
# Qualification fixture expansion; template bytes remain inert data.
import json
from pathlib import Path
cases=json.loads(Path(__file__).with_name('RecoveryCases.json').read_text());rows=[]
for case in cases:
 for mode in ('lax','strict','strict2'):
  policy=case.get(mode,case.get('all')); assert policy is not None
  row={'id':'sp024/'+case['name']+'/'+mode,'mode':mode,'sourceBytes':list(case['source'].encode()),'expected':policy['outcome'],'expectedCalls':policy.get('calls',{})}
  if 'output' in policy:row['expectedBytes']=list(policy['output'].encode())
  rows.append(row)
assert len(rows)==len({r['id'] for r in rows})==54
print(json.dumps(rows,ensure_ascii=False))
