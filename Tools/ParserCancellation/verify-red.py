#!/usr/bin/env python3
"""Fail closed when historical or extended RED observations drift."""
import argparse,json
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--original',type=Path,required=True);p.add_argument('--extended',type=Path,required=True);a=p.parse_args()
expected=json.loads((Path(__file__).parent/'original-red-expected.json').read_text())['rows']
original=json.loads(a.original.read_text());extended=json.loads(a.extended.read_text())
def key(row):return (row['phase'],row['mode'],row.get('sourceBytes'))
def index(rows):
 d={}
 for row in rows:
  k=key(row)
  if k in d:raise ValueError(f'duplicate identity: {k}')
  d[k]=row
 return d
known=index(expected);actual=index(original['rows'])
if len(known)!=43 or set(known)!=set(actual) or original['failureCount']!=18:raise ValueError('original identity/count mismatch')
for k,e in known.items():
 r=actual[k]
 if r['outcome']!=e['historicalOutcome'] or r['gateReached'] is not True:raise ValueError(f'original observation drift: {k}')
rows=extended['rows']; ids=[(x['kind'],x['mode'],x.get('quote')) for x in rows]
if len(rows)!=60 or len(set(ids))!=60 or extended['failureCount']!=36 or extended['normalFailureCount']!=0:raise ValueError('extended identity or count mismatch')
if any(r['gateReached'] is not True or r['outcome'] in ('other','limit','recovered') for r in rows):raise ValueError('missed gate or operational error')
for r in rows:
 kind,mode=r['kind'],r['mode'];out=r['outcome']; c=r['counters']
 if kind=='nested_synthetic_cancel':
  if r['synthetic'] is not True or c.get('nested_catch_cancellation')!=1 or out!='syntax':raise ValueError('synthetic catch control drift')
 elif kind=='nested_quoted_natural':
  if r['synthetic'] is not False or c.get('nested_lexer_entry')!=1 or c.get('nested_catch_cancellation',0)!=0 or out!='cancellation':raise ValueError('natural nested witness drift')
 elif kind in ('deep_validation','wide_validation','validation_final'):
  if out!='success':raise ValueError('validation RED drift')
 elif kind.startswith('unterminated_quote_') or kind.startswith('public_'):
  if out!=('syntax' if mode in ('lax','strict') else 'cancellation'):raise ValueError('quote RED drift')
 elif out!='cancellation':raise ValueError('positive cancellation control drift')
print(json.dumps({'status':'RED-observations-accounted','original':43,'originalFailures':18,'extended':60,'extendedFailures':36,'syntheticCatchIsNotNaturalReachability':True},indent=2))
