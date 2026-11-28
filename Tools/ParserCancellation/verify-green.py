#!/usr/bin/env python3
"""Verify GREEN controls against retained RED identities and work evidence."""
import argparse,json
from pathlib import Path
p=argparse.ArgumentParser()
for name in ['original','extended','race','boundaries','work','historical-work','baseline-semantics','green-semantics','lookaheads']:
 p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args();d=lambda path:json.loads(path.read_text())
original,extended,race,boundaries,work,historical,baseline,green,lookaheads=(d(getattr(a,n.replace('-','_'))) for n in ['original','extended','race','boundaries','work','historical-work','baseline-semantics','green-semantics','lookaheads'])
known=d(Path(__file__).parent/'original-red-expected.json')['rows']
def key(row):return(row['phase'],row['mode'],row.get('sourceBytes'))
expected={key(x) for x in known};actual={key(x) for x in original['rows']}
if len(expected)!=43 or len(original['rows'])!=43 or expected!=actual or original['failureCount']!=0:raise ValueError('original identity or result mismatch')
if any(r['gateReached'] is not True or r['outcome']!='cancellation' for r in original['rows']):raise ValueError('original gate or cancellation mismatch')
rows=extended['rows'];ids={(r['kind'],r['mode'],r.get('quote')) for r in rows}
if len(rows)!=60 or len(ids)!=60 or extended['failureCount']!=0 or extended['normalFailureCount']!=0:raise ValueError('extended identity or result mismatch')
if any(r['gateReached'] is not True or r['outcome']!='cancellation' for r in rows):raise ValueError('extended gate or cancellation mismatch')
for r in rows:
 if r['kind']=='nested_quoted_natural':
  if r['synthetic'] is not False or r['counters'].get('nested_lexer_entry')!=1 or r['counters'].get('nested_catch_cancellation')!=1:raise ValueError('natural nested cancellation was not propagated through catch')
 if r['kind']=='nested_synthetic_cancel':
  if r['synthetic'] is not True or r['counters'].get('nested_catch_cancellation')!=1:raise ValueError('synthetic catch control mismatch')
if len(race['rows'])!=3 or race['failureCount']!=0 or any(not x['gateReached'] or x['outcome']!='success' for x in race['rows']):raise ValueError('post-checkpoint race mismatch')
rows=boundaries['rows'];identities={(x['operation'],x['phase'],x['mode']) for x in rows}
wanted={(o,p,m) for o in ('inspect','dependency','dependency_exact','render','recovering') for p in ('before','after') for m in ('lax','strict','strict2')}
if len(rows)!=30 or identities!=wanted or boundaries['failureCount']!=0:raise ValueError('public completion boundary mismatch')
for x in rows:
 want='cancellation' if x['phase']=='before' else 'success'
 if x['gateReached'] is not True or x['outcome']!=want:raise ValueError('public boundary result mismatch')
def clean(rows):
 output=[]
 for row in rows:
  row=dict(row);c=dict(row['counters']);c.pop('after_final_checkpoint',None);c.pop('validation_final',None);row['counters']=c;output.append(row)
 return output
if len(work['rows'])!=360 or work['failures'] or clean(work['rows'])!=clean(historical['rows']) or clean(work['renderBudgetChecks'])!=clean(historical['renderBudgetChecks']):raise ValueError('work or historical comment-work drift')
if baseline!=green or len(green['rows'])!=171 or green['operationalFailures']!=0:raise ValueError('noncancelled semantic observations differ')
if len(lookaheads['rows'])!=12 or lookaheads['failureCount']!=0:raise ValueError('quote lookahead cancellation mismatch')
for x in lookaheads['rows']:
 label='quote_probe' if x['kind'].startswith('quote_probe') else 'quote_lookahead'
 if not x['gateReached'] or x['outcome']!='cancellation' or not 256<=x['counters'].get(label,0)<=512:raise ValueError('quote lookahead checkpoint mismatch')
print(json.dumps({'status':'passed','originalCancellation':43,'extendedCancellation':60,'publicBoundaries':30,'permittedTemplateRaces':3,'semanticObservations':171,'workObservations':360,'commentWork':'unchanged','quoteLookaheads':12},indent=2))
