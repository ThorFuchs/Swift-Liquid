#!/usr/bin/env python3
"""Check source-bound diagnostic observations without rewriting input fixtures."""
import argparse,json,sys
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('fixtures',type=Path);p.add_argument('observations',type=Path);a=p.parse_args()
fixtures=json.loads(a.fixtures.read_text());data=json.loads(a.observations.read_text());rows=data['rows']
expected={x['id']:x for x in fixtures};actual={x['id']:x for x in rows}
if len(expected)!=len(fixtures) or len(actual)!=len(rows) or expected.keys()!=actual.keys():raise SystemExit('identity drift')
failures=[]
for identity,fixture in expected.items():
 row=actual[identity];wanted=fixture.get('expectedReason')
 if row.get('outcome')!=fixture['expected'] or row.get('calls')!=fixture['expectedCalls'] or (wanted is not None and row.get('reason')!=wanted):failures.append({'id':identity,'outcome':row.get('outcome'),'actualReason':row.get('reason'),'expectedReason':wanted,'calls':row.get('calls')})
print(json.dumps({'identities':len(fixtures),'failures':failures},indent=2))
sys.exit(1 if failures else 0)
