#!/usr/bin/env python3
import json
from pathlib import Path
r=Path(__file__).parent
m=json.loads((r/'CLI-COMMAND-MATRIX.json').read_text());o=json.loads((r/'evidence/observations.json').read_text());s=json.loads((r/'CLI-DIAGNOSTICS-SCHEMA.json').read_text());a=json.loads((r/'evidence/output-alias.json').read_text())
assert m['source']['candidateCommit']==o['candidateCommit']=='f649c43f9897a360fa484a7bbc3fc1c979f21649'
assert len({x['id'] for x in o['rows']})==len(o['rows'])==26
assert {x['command'] for x in m['commands']}=={'render','validate','analyze','--help / no arguments','--version'}
assert len({x['option'] for x in m['options']})==11
assert s['properties']['kind']['const']=='liquid.diagnostics' and 'NOT RATIFIED' in s['title']
assert a['before']!=a['after'] and a['exitCode']==0
assert (r/'evidence/check-cli.exit').read_text().strip()=='exit=0' and '60 CLI behavior cases passed.' in (r/'evidence/check-cli.log').read_text()
assert (r/'evidence/observe-cli.exit').read_text().strip()=='exit=0'
print('PASS: CLI source identity, 26 unique scoped observations, 11 option records, alias witness, 60-case CLI receipt and draft schema JSON.')
print('Schema syntax check is not JSON Schema validation; no proposed CLI behavior is claimed implemented.')
