#!/usr/bin/env python3
"""Authored conditional inputs; no template code is evaluated by this generator."""
import json
from pathlib import Path
valid=[
 ('if-true','{% if true %}T{% else %}F{% endif %}','T'),
 ('if-false','{% if false %}T{% else %}F{% endif %}','F'),
 ('elsif','{% if false %}A{% elsif 2>1 %}B{% else %}C{% endif %}','B'),
 ('unless-false','{% unless false %}T{% else %}F{% endunless %}','T'),
 ('unless-true','{% unless true %}T{% else %}F{% endunless %}','F'),
 ('unless-elsif','{% unless true %}A{% elsif 2>1 %}B{% else %}C{% endunless %}','B'),
 ('nested','{% if true %}A{% unless false %}B{% if false %}X{% else %}C{% endif %}{% endunless %}D{% endif %}','ABCD'),
 ('sibling','{% if true %}A{% endif %}{% if false %}B{% else %}C{% endif %}','AC'),
 ('statements',"{% if true %}{% assign x = 'Q' %}{% echo x %}{{ x }}{% endif %}",'QQ'),
 ('trim','a  {%- if true -%}  b  {%- else -%}  x  {%- endif -%}  c','abc'),
 ('protected',"{% if true %}{% comment %}{{ hidden.v }}{% endcomment %}{% raw %}{{ hidden.v }}{% endraw %}{% endif %}",'{{ hidden.v }}'),
 ('liquid',"{% liquid\n if true\n echo 'T'\n else\n echo 'F'\n endif\n %}",'T'),
]
negative=[
 ('missing-endif','{% if true %}A'),('missing-endunless','{% unless true %}A'),
 ('unexpected-else','{% else %}'),('unexpected-elsif','{% elsif true %}'),
 ('unexpected-endif','{% endif %}'),('unexpected-endunless','{% endunless %}'),
 ('mismatched-close','{% if true %}A{% endunless %}'),('nested-mismatched','{% if true %}{% unless true %}A{% endif %}{% endunless %}'),
 ('empty-condition','{% if %}A{% endif %}'),('empty-elsif','{% if false %}A{% elsif %}B{% endif %}'),
 ('trailing-header','{% if true xyz %}A{% endif %}'),
]
characterize=[
 ('double-else','{% if false %}A{% else %}B{% else %}C{% endif %}'),
 ('elsif-after-else','{% if false %}A{% else %}B{% elsif true %}C{% endif %}'),
 ('else-markup','{% if false %}A{% else ignored %}B{% endif %}'),
 ('end-markup','{% if true %}A{% endif ignored %}'),
]
rows=[]
for name,source,output in valid:
 for mode in ('lax','strict','strict2'):rows.append({'id':f'sp031/{name}/{mode}','mode':mode,'sourceBytes':list(source.encode()),'expectation':'output','expectedBytes':list(output.encode())})
for name,source in negative:
 for mode in ('lax','strict','strict2'):rows.append({'id':f'sp031/{name}/{mode}','mode':mode,'sourceBytes':list(source.encode()),'expectation':'reject'})
for name,source in characterize:
 for mode in ('lax','strict','strict2'):rows.append({'id':f'sp031/{name}/{mode}','mode':mode,'sourceBytes':list(source.encode()),'expectation':'characterize'})
Path(__file__).with_name('ConditionalBlockCases.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
