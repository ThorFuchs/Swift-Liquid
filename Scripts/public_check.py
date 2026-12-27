#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check fixture integrity, attribution and package boundaries without building."""
import hashlib
import json
import re
import subprocess
from workflow_policy import audit, load_yaml
from package_boundary import TRAIT_PACKAGES, check_manifest_source
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
pins = json.loads((ROOT / 'Documentation/ConformancePins.json').read_text())
fixture = ROOT / pins['goldenLiquid']['path']
assert hashlib.sha256(fixture.read_bytes()).hexdigest() == pins['goldenLiquid']['sha256'], 'Fixture hash changed'
cases = json.loads(fixture.read_text())['tests']
assert len(cases) == pins['goldenLiquid']['cases'] == 1098, 'Fixture count changed'
assert len({case['name'] for case in cases}) == len(cases), 'Duplicate fixture names'
probe_pin = pins['authoredProbes']
probes = ROOT / probe_pin['path']
assert hashlib.sha256(probes.read_bytes()).hexdigest() == probe_pin['sha256'], 'Probe hash changed'
probe_cases = json.loads(probes.read_text())['tests']
assert len(probe_cases) == probe_pin['cases'] == 221, 'Probe count changed'
assert len({case['name'] for case in probe_cases}) == len(probe_cases), 'Duplicate probe names'
for pin, count in [(pins['recoveredErrors'], 1), (pins['rubyDate']['grammarCases'], 337), (pins['dateFilters'], 376),
                   (pins['customFilters'], 15)]:
    path = ROOT / pin['path']
    assert hashlib.sha256(path.read_bytes()).hexdigest() == pin['sha256'], f"Pinned data changed: {path}"
    records = json.loads(path.read_text())['tests']
    assert len(records) == pin['cases'] == count, f"Pinned count changed: {path}"
    if isinstance(records, list):
        assert len({case['name'] for case in records}) == count, 'Duplicate date case names'
source_pin = pins['rubyDate']['source']
assert hashlib.sha256((ROOT / source_pin['path']).read_bytes()).hexdigest() == source_pin['sha256'], 'Upstream date source changed'
assert 'Redistribution and use' in (ROOT / 'Licenses/RubyDate/BSDL').read_text(), 'Missing Ruby BSD terms'
assert 'MIT License' in (fixture.parent / 'LICENSE').read_text(), 'Missing corpus license'
manifest = (ROOT / 'Package.swift').read_text()
boundary = check_manifest_source(manifest)
assert not boundary, 'Root dependency boundary (ADR-0001, ADR-0002): ' + '; '.join(boundary)
assert (ROOT / 'Package.resolved').is_file(), 'Package.resolved must be committed (decision D2)'
# The root file also pins the trait packages (Jekyll, Macros); a path consumer of Liquid
# resolves only the core pins (ADR-0002 and ADR-0004 amendments).
root_pins = [pin for pin in json.loads((ROOT / 'Package.resolved').read_text())['pins']
             if pin['identity'] not in TRAIT_PACKAGES]
path_consumers = [manifest_path for manifest_path in sorted([*(ROOT / 'Examples').glob('*/Package.swift'),
                                                             *(ROOT / 'Tools').glob('*/Package.swift')])
                  if 'path: "../.."' in manifest_path.read_text()]
for example in path_consumers:
    pinned = example.parent / 'Package.resolved'
    assert pinned.is_file() and json.loads(pinned.read_text())['pins'] == root_pins, \
        f'Path-consumer pins must be committed and match the root Package.resolved: {pinned.parent.name}'
assert '.library(name: "Liquid"' in manifest and '.executable(name: "liquid"' in manifest
products = re.findall(r'\.(library|executable)\(name: "([^"]+)"', manifest)
assert products == [('library', 'Liquid'), ('library', 'LiquidJekyll'), ('executable', 'liquid'), ('library', 'LiquidMacros')], \
    f'Products must be exactly Liquid, LiquidJekyll, liquid and LiquidMacros (ADR-0002, ADR-0004): {products}'
for path in (ROOT / 'Sources').rglob('*.swift'):
    source = path.read_text()
    assert '@unchecked' not in source, f'Unchecked concurrency: {path}'
    assert 'SPDX-License-Identifier: Apache-2.0' in source, f'Missing license: {path}'
print(f'Public checks passed; {len(cases)} intact independent fixtures and {len(probe_cases)} authored probes.')

# Tracked files must not carry personal home directories. Hosted runner and
# documented generic accounts remain allowed. The checkers below name a
# private path deliberately as a negative control.
HOME_PATH = re.compile(rb'/(?:Users|home)/(?!(?:runner|ubuntu|user|Shared)/)[A-Za-z0-9._-]+/')
HOME_PATH_CONTROLS = {'Scripts/build_documentation_site.py', 'Scripts/check_documentation_contract.py',
                      'Scripts/public_check.py'}
IGNORED_PARTS = {'.git', '.build', '.swiftpm', 'Artifacts', '__pycache__'}


def tracked_paths():
    if (ROOT / '.git').exists():
        listed = subprocess.run(['git', 'ls-files', '-z'], cwd=ROOT, capture_output=True, check=True).stdout
        return [name.decode() for name in listed.split(b'\0') if name]
    # A clean source archive contains exactly the tracked inventory.
    return [path.relative_to(ROOT).as_posix() for path in ROOT.rglob('*')
            if path.is_file() and not IGNORED_PARTS.intersection(path.relative_to(ROOT).parts)]


assert HOME_PATH.search(b'/Users/someone/project/file') and not HOME_PATH.search(b'/Users/runner/work/x')
private_paths = sorted(name for name in tracked_paths()
                       if name not in HOME_PATH_CONTROLS and (ROOT / name).is_file()
                       and HOME_PATH.search((ROOT / name).read_bytes()))
assert not private_paths, f'Personal home directories in tracked files: {private_paths[:10]}'
print('No personal home directories in tracked files.')

audit(ROOT / '.github/workflows/ci.yml')
spi = load_yaml((ROOT / '.spi.yml').read_text())
assert spi == {'version': 1, 'external_links': {'documentation': 'https://thorfuchs.github.io/Swift-Liquid/'}}, 'Review package-index documentation metadata'
print('Hosted contribution/publishing policy and package discovery metadata passed.')
