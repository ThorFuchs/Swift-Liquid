#!/usr/bin/env python3
"""Authored SP02.5.1 comparisons. No fixture expressions are executed."""
import json
from pathlib import Path
operators = {
    'eq': ('==', ('1','1'), ('1','2')),
    'ne': ('!=', ('1','2'), ('1','1')),
    'diamond': ('<>', ('1','2'), ('1','1')),
    'lt': ('<', ('1','2'), ('2','1')),
    'gt': ('>', ('2','1'), ('1','2')),
    'le': ('<=', ('1','1'), ('2','1')),
    'ge': ('>=', ('1','1'), ('1','2')),
}
spaces = {'both': (' ',' '), 'neither': ('',''), 'left': (' ',''), 'right': ('',' ')}
rows=[]
for name,(op,true_pair,false_pair) in operators.items():
 for truth,(left,right) in [('true',true_pair),('false',false_pair)]:
  for spacing,(before,after) in spaces.items():
   source='{% if '+left+before+op+after+right+' %}'
   for mode in ('lax','strict','strict2'):
    rows.append({'id':f'sp0251/{name}/{truth}/{spacing}/{mode}', 'sourceBytes':list(source.encode()),'mode':mode,
      'expected':'output','expectedBytes':list(('T' if truth=='true' else 'F').encode()),'expectedCalls':{},'trace':[]})
Path(__file__).with_name('AdjacentComparisonCases.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
