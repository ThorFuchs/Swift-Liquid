#!/usr/bin/env python3
import json
from pathlib import Path
r=Path(__file__).parent
c=json.loads((r/'COMPATIBILITY-MATRIX.json').read_text());m=json.loads((r/'CAPABILITY-MATRIX.json').read_text());s=json.loads((r/'CLI-DIAGNOSTICS-SCHEMA.json').read_text());f=json.loads((r/'fixtures/CLI-CONTRACT-FIXTURES.json').read_text())
assert len(c['rows'])==len({x['id'] for x in c['rows']})==382
assert m['predecessorCompileMatrix']['accepted']==26 and m['predecessorCompileMatrix']['rejected']==54
assert s['properties']['kind']['const']=='liquid.diagnostics' and s['properties']['schemaVersion']['const']==1
assert f['status']=='PROPOSED_NOT_EXECUTED' and len(f['fixtures'])==4
assert (r/'evidence/typecheck.exit').read_text().strip()=='exit=0'
assert (r/'PUBLIC-API-SIGNATURES.swift.txt').read_bytes()==(r/'prototypes/Signatures.swift').read_bytes()
print('PASS: 382 unique compatibility identities; retained 80-call totals; schema/fixture JSON parse; type-check receipt and canonical signature file match.')
print('This validates structural accounting only: proposed behavior and schema semantics are not implemented or independently qualified.')
