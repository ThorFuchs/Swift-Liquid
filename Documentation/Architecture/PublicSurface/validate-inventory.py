#!/usr/bin/env python3
import json, sys
from pathlib import Path
root=Path(__file__).parent
inventory=json.loads((root/'PUBLIC-API-INVENTORY.json').read_text())
rows=inventory['rows']
ids=[r['id'] for r in rows]
assert len(ids)==len(set(ids)), 'duplicate symbol identity'
for version in ('release','current'):
 graph=json.loads((root/'evidence'/f'{version}-Liquid.symbols.json').read_text())
 reference={s['identifier']['precise'] for s in graph['symbols']}
 key='published' if version=='release' else 'development'
 actual={r['id'] for r in rows if r[key] is not None}
 assert reference==actual, (version,len(reference-actual),len(actual-reference))
 assert inventory['relationships'][version]==graph['relationships'], 'relationships changed'
 print(f'{version}: {len(actual)} symbols, {len(graph["relationships"])} graph relationships; identity accounting passed')
assert all(r['semanticCompatibility']=='NOT_ASSESSED' for r in rows)
print('Per-declaration semantic and migration reviews remain pending; census accounting is not a compatibility verdict.')
