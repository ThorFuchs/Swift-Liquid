#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify the library against the newest Swift-JSON major its manifest admits.

The root `Package.resolved` pins Swift-JSON 1.x, which every other lane uses. The
manifest admits `"1.14.0"..<"3.0.0"` (maintainer decision, 2026-12-20), so this lane
copies the tracked source into a directory named `Swift-Liquid` (package identity),
resolves Swift-JSON to the highest admitted release, requires major 2, and runs the
warnings-as-errors build and the full inventoried test suite there. The checkout
itself is never modified.
"""
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
from ci import ROOT, environment, swift
from package_boundary import check_pins
from test_evidence import qualify

EXPECTED_MAJOR = '2'
OUTPUT = ROOT / 'Artifacts/swift-json-2'
OUTPUT.mkdir(parents=True, exist_ok=True)
receipt = {'schemaVersion': 1, 'status': 'failed', 'expectedMajor': EXPECTED_MAJOR, 'commands': []}

try:
    with tempfile.TemporaryDirectory(prefix='swift-liquid-json2-') as directory:
        workspace = Path(directory)
        env = environment()
        env.update(GIT_TERMINAL_PROMPT='0')

        def run(command, name, check=True):
            if command[:len(swift())] == swift():
                position = len(swift()) + 1 if command[len(swift())] == 'package' else len(command)
                command = command[:position] + shlex.split(env.get('LIQUID_SWIFTPM_FLAGS', '')) + command[position:]
            result = subprocess.run(command, cwd=copy, env=env, capture_output=True, text=True)
            (OUTPUT / (name + '.log')).write_text(result.stdout + result.stderr)
            receipt['commands'].append({'name': name, 'command': command, 'exitCode': result.returncode})
            if check and result.returncode:
                raise RuntimeError(f'{name} failed; inspect its retained log')
            return result

        copy = workspace / 'Swift-Liquid'
        tracked = subprocess.run(['git', 'ls-files', '-z'], cwd=ROOT, capture_output=True, check=True).stdout
        for name in filter(None, tracked.decode().split('\0')):
            source = ROOT / name
            if source.is_file():
                (copy / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, copy / name)
        run(swift() + ['package', 'update', 'swift-json'], 'resolve')
        problems, pin = check_pins(json.loads((copy / "Package.resolved").read_text()), allow_jekyll=True)
        version = (pin or {}).get('state', {}).get('version') or ''
        receipt['resolvedSwiftJSON'] = (pin or {}).get('state')
        if problems or version.split('.')[0] != EXPECTED_MAJOR:
            raise RuntimeError(f'Expected Swift-JSON {EXPECTED_MAJOR}.x, resolved {version or "nothing"}: {problems}')
        run(swift() + ['build', '-Xswiftc', '-warnings-as-errors'], 'debug-build')
        events = OUTPUT / 'tests.events.jsonl'
        result = run(swift() + ['test', '--event-stream-version', '0', '--event-stream-output-path', str(events)],
                     'tests', check=False)
        evidence = qualify(events, ROOT / 'Tests/TestInventory.json', 'full', result.returncode)
        (OUTPUT / 'tests.json').write_text(json.dumps(evidence, indent=2) + '\n')
        receipt['tests'] = {k: v for k, v in evidence.items() if k != 'functions'}
        if evidence['status'] != 'passed':
            raise RuntimeError('Tests against Swift-JSON 2 failed structured admission')
        receipt['status'] = 'passed'
except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
    receipt['error'] = str(error)
(OUTPUT / 'swift-json-2.json').write_text(json.dumps(receipt, indent=2) + '\n')
print(json.dumps({k: v for k, v in receipt.items() if k != 'commands'}, indent=2))
raise SystemExit(0 if receipt['status'] == 'passed' else 1)
