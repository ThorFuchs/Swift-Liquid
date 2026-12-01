#!/usr/bin/env python3
"""Authored boundary, capability, and semantic-operand controls."""
import json
from pathlib import Path
valid=[
 ('decimal','1.5<2',True,[]),('boolean','true==true',True,[]),('string',"'a==b'=='a==b'",True,[]),
 ('quoted-key',"obj['a.b']=='literal dot'",True,[]),('operator-key',"obj['a==b']==nil",True,[]),
 ('unicode',"λ.κ=='Unicode'",True,[]),('dynamic-key','bounds[left]==2',True,[]),
 ('mixed-int-double','9007199254740993>9007199254740992.0',True,[]),
 ('multiline','\n1==1\n',True,[]),
 ('host-both','gh1.v!=gh2.v',True,['gh1','gh2']),('host-false','gh1.v==gh2.v',False,['gh1','gh2']),
 ('host-short-circuit',"gh1.v=='A' or gh2.v=='B' and gh3.v=='C'",True,['gh1']),
 ('host-right-assoc',"gh1.v=='A' and gh2.v=='B' or gh3.v=='C'",True,['gh1','gh2']),
 ('quoted-markup',"'{% render boom.v %}'=='{% render boom.v %}'",True,[]),
 ('word-in-identifier','aandb==nil',True,[]),
]
invalid=['1===1','1!==2','1<==2','1><2','1<>==2','1==','==1','+gh1.v==\'A\'','.gh1.v==\'A\'','1<gh1.v==2','gh1.v!==gh2.v']
rows=[]
for name,condition,truth,trace in valid:
 for mode in ('lax','strict','strict2'):
  rows.append({'id':f'sp0251/extended/{name}/{mode}','sourceBytes':list(('{% if '+condition+' %}').encode()),'mode':mode,'expected':'output','expectedBytes':list(('T' if truth else 'F').encode()),'expectedCalls':{x:trace.count(x) for x in set(trace)},'trace':trace})
for index,condition in enumerate(invalid):
 for mode in ('lax','strict','strict2'):
  rows.append({'id':f'sp0251/reject/{index}/{mode}','sourceBytes':list(('{% if '+condition+' %}').encode()),'mode':mode,'expected':'unsupported','expectedCalls':{},'observationOnly':True})
Path(__file__).with_name('AdjacentExtendedCases.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
