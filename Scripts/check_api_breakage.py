#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Fail when the public API breaks against the last release of this major.

Reads `Documentation/APICompatibility.json`: the baseline tag, the products to
compare and the exact digester lines the maintainer admitted. Fetches the
baseline tag when the checkout lacks it, runs
`swift package diagnose-api-breaking-changes` with those lines as the breakage
allowlist and writes a receipt. The checkout itself is never modified.
"""
import json
from pathlib import Path
import shlex
import subprocess
import tempfile
from ci import ROOT, environment, swift

CONFIG = ROOT / 'Documentation/APICompatibility.json'
OUTPUT = ROOT / 'Artifacts/api'
OUTPUT.mkdir(parents=True, exist_ok=True)
config = json.loads(CONFIG.read_text())
receipt = {'schemaVersion': 1, 'status': 'failed', 'baseline': config['baseline'],
           'products': config['products'], 'commands': []}
env = environment()
env.update(GIT_TERMINAL_PROMPT='0')


def run(command, name, check=True):
    if command[:len(swift())] == swift():
        position = len(swift()) + 1
        command = command[:position] + shlex.split(env.get('LIQUID_SWIFTPM_FLAGS', '')) + command[position:]
    result = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)
    (OUTPUT / (name + '.log')).write_text(result.stdout + result.stderr)
    receipt['commands'].append({'name': name, 'command': command, 'exitCode': result.returncode})
    if check and result.returncode:
        raise RuntimeError(f'{name} failed; see {OUTPUT / (name + ".log")}')
    return result


try:
    baseline = config['baseline']
    tag = f'refs/tags/{baseline}'
    if run(['git', 'rev-parse', '--verify', '--quiet', tag], 'baseline-present', check=False).returncode:
        run(['git', 'fetch', '--no-tags', '--depth=1', 'origin', f'{tag}:{tag}'], 'baseline-fetch')
    with tempfile.TemporaryDirectory(prefix='swift-liquid-api-') as directory:
        allowlist = Path(directory) / 'allowlist.txt'
        allowlist.write_text(''.join(line + '\n' for line in config['allowedBreakages']))
        products = [argument for product in config['products'] for argument in ('--products', product)]
        run(swift() + ['package', 'diagnose-api-breaking-changes', baseline, *products,
                       '--breakage-allowlist-path', str(allowlist)], 'diagnose-api-breaking-changes')
    receipt['status'] = 'passed'
finally:
    (OUTPUT / 'api-receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
