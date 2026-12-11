#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Executable controls for the API-I02 CLI contract."""
import json, os, subprocess, sys, tempfile
from pathlib import Path
binary = str(Path(sys.argv[1]).resolve())
failures = []

def check(name, condition, detail):
    print(('PASS' if condition else 'FAIL') + ' ' + name + ': ' + str(detail))
    if not condition: failures.append(name)

with tempfile.TemporaryDirectory() as td:
    root = Path(td); source = root / 'source.liquid'; source.write_text("{{ 'changed' | upcase }}")
    proc = subprocess.Popen([binary, 'render', '-', '--data', '-', '--diagnostics', 'json'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        code = proc.wait(timeout=2)
        out = proc.stdout.read(); err = proc.stderr.read()
        try: payload = json.loads(err); diag = payload['diagnostics'][0]['code']
        except Exception: diag = None
        check('stdin-conflict-before-read', code == 2 and not out and diag == 'cli.usage.stdin_conflict', {'exit': code, 'stdout': repr(out), 'stderr': repr(err)})
    except subprocess.TimeoutExpired:
        proc.kill(); out, err = proc.communicate(); check('stdin-conflict-before-read', False, {'blockedOnOpenStdin': True, 'stdout': repr(out), 'stderr': repr(err)})
    before = source.read_bytes()
    r = subprocess.run([binary, 'render', str(source), '--output', str(source), '--diagnostics', 'json'], capture_output=True)
    try: diag = json.loads(r.stderr)['diagnostics'][0]['code']
    except Exception: diag = None
    check('output-input-alias', r.returncode == 2 and source.read_bytes() == before and not r.stdout and diag == 'cli.usage.destination_alias', {'exit':r.returncode,'unchanged':source.read_bytes() == before,'stderr':repr(r.stderr)})
    source.write_text('{{ user.name }}')
    a=subprocess.run([binary,'analyze',str(source),'--format','json'],capture_output=True)
    b=subprocess.run([binary,'inspect','template',str(source),'--format','json'],capture_output=True)
    check('canonical-inspection', a.returncode == b.returncode == 0 and a.stdout == b.stdout, {'analyze':a.returncode,'inspect':b.returncode,'stderr':repr(b.stderr)})
    c=subprocess.run([binary,'validate',str(source),'--diagnostics','json'],capture_output=True)
    try: doc=json.loads(c.stderr)
    except Exception: doc=None
    check('successful-json-diagnostics', c.returncode == 0 and doc == {'kind':'liquid.diagnostics','schemaVersion':1,'diagnostics':[]}, {'exit':c.returncode,'stderr':repr(c.stderr)})
    d=subprocess.run([binary,'render','missing','--unknown','--diagnostics','json'],capture_output=True)
    try: code=json.loads(d.stderr)['diagnostics'][0]['code']
    except Exception: code=None
    check('early-json-usage-error', d.returncode == 2 and code == 'cli.usage.invalid' and not d.stdout, {'exit':d.returncode,'stderr':repr(d.stderr)})
print('failures:',len(failures),failures)
sys.exit(bool(failures))
