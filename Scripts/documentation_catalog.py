#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Adapted from Swift-JSON's documentation_catalog.py; Copyright 2026 Thor Fuchs.
"""Qualify authored public comments and the exact executable README examples."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = Path('Examples/READMEConsumer/Sources/LiquidREADMEConsumer/main.swift')
BASELINE = Path('Documentation/PublicAPI-1.3.0.json')
BASELINE_SHA256 = '09271e97eeae6236ae1059325ec4b9ebffe39d12b4e8d7a2317c44cc90fc09ed'
# Deliberate 4.0 breaks of the 1.3.0 baseline. Each entry names the exact published
# declaration, its exact replacement and the decision that approved it. An entry only
# admits that one replacement; a stale entry or any other change still fails. WP6
# replaces this register with the 4.0 baseline and its reviewed diff.
APPROVED_BREAKS = {
    's:6Liquid0A5ValueO7integeryACSicACmF': {
        'declaration': 'case integer(Int)',
        'replacement': 's:6Liquid0A5ValueO7integeryACs5Int64VcACmF',
        'replacementDeclaration': 'case integer(Int64)',
        'decision': 'ADR-0003 (D7, WP14): platform-independent Int64 integer domain',
    },
    's:6Liquid0A5ValueO14integerLiteralACSi_tcfc': {
        'declaration': 'init(integerLiteral value: Int)',
        'replacement': 's:6Liquid0A5ValueO14integerLiteralACs5Int64V_tcfc',
        'replacementDeclaration': 'init(integerLiteral value: Int64)',
        'decision': 'ADR-0003 (D7, WP14): platform-independent Int64 integer domain',
    },
}


def public_symbols(graph, root=ROOT):
    data = json.loads(graph.read_text())
    if data.get('module', {}).get('name') != 'Liquid':
        raise ValueError('Expected the Liquid compiler symbol graph')
    symbols = {}
    for symbol in data['symbols']:
        location = symbol.get('location')
        if not location or symbol['kind']['identifier'] == 'swift.extension':
            continue  # Compiler synthesis and extension containers are not authored declarations.
        source = Path(unquote(urlparse(location['uri']).path)).resolve()
        relative = source.relative_to(root.resolve())
        if relative.parts[:2] != ('Sources', 'Liquid') or not source.is_file():
            raise ValueError('Public declaration outside Liquid sources: ' + str(relative))
        if symbol['accessLevel'] != 'public':
            raise ValueError('Non-public declaration in public graph')
        symbols[symbol['identifier']['precise']] = symbol
    if not symbols:
        raise ValueError('No authored public Liquid declarations')
    return sorted(symbols.values(), key=lambda s: s['identifier']['precise'])


def verify_comments(symbols):
    errors = []
    for symbol in symbols:
        text = '\n'.join(line['text'] for line in symbol.get('docComment', {}).get('lines', []))
        label = '.'.join(symbol['pathComponents'])
        if not text.strip() or text.lstrip().startswith('- '):
            errors.append(label + ': missing summary')
        for parameter in symbol.get('functionSignature', {}).get('parameters', []):
            name = parameter.get('internalName', parameter['name'])
            if not re.search(r'^\s*- (?:Parameter )?' + re.escape(name) + r':\s*\S', text, re.M):
                errors.append(label + ': missing parameter ' + name)
    return {'authoredPublicDeclarations': len(symbols), 'errors': errors,
            'policy': 'Summaries and named parameters on every authored public declaration; synthesis and extension containers excluded.'}


def verify_public_baseline(symbols, baseline, approved={}):
    declarations = baseline.get('declarations', [])
    if not declarations or len({s['identifier'] for s in declarations}) != len(declarations):
        raise ValueError('Empty or duplicate published public API baseline')
    current = {s['identifier']['precise']: ''.join(f['spelling'] for f in s['declarationFragments']) for s in symbols}
    errors, admitted = [], []
    published = {s['identifier']: s for s in declarations}
    for identifier, entry in approved.items():
        if identifier not in published or published[identifier]['declaration'] != entry['declaration']:
            errors.append(identifier + ': approved break does not name a published declaration')
    for symbol in declarations:
        label = '.'.join(symbol['path'])
        entry = approved.get(symbol['identifier'])
        if entry and symbol['identifier'] not in current and entry['declaration'] == symbol['declaration']:
            if current.get(entry['replacement']) == entry['replacementDeclaration']:
                admitted.append({'path': label, 'from': entry['declaration'],
                                 'to': entry['replacementDeclaration'], 'decision': entry['decision']})
            else:
                errors.append(label + ': approved replacement absent or changed')
        elif entry:
            errors.append(label + ': approved break is stale')
        elif symbol['identifier'] not in current:
            errors.append(label + ': published declaration removed')
        elif current[symbol['identifier']] != symbol['declaration']:
            # Swift 6.4's symbol graph prints stored properties with observers
            # as explicit get/set accessors. This specific property retains its
            # stored declaration, type and both public accessors.
            observed_stored_property = (
                symbol['identifier'] == 's:6Liquid0A6LimitsV12nestingDepthSivp'
                and symbol['declaration'] == 'var nestingDepth: Int'
                and current[symbol['identifier']] == 'var nestingDepth: Int { get set }'
            )
            if not observed_stored_property:
                errors.append(label + ': published declaration changed')
    return {'baselineRelease': baseline['release'], 'baselineCommit': baseline['commit'],
            'baselineDeclarations': len(declarations), 'currentDeclarations': len(symbols),
            'approvedBreaks': admitted, 'errors': errors}


def published_baseline():
    raw = (ROOT / BASELINE).read_bytes()
    if hashlib.sha256(raw).hexdigest() != BASELINE_SHA256:
        raise ValueError('Published 1.3.0 API baseline changed')
    return json.loads(raw)


def readme_examples(text):
    blocks = re.findall(r'^```swift\n(.*?)\n```', text, re.M | re.S)
    if len(blocks) < 3 or not blocks[0].startswith('.package(') or not blocks[1].startswith('.product('):
        raise ValueError('Expected two installation fragments followed by standalone Swift examples')
    imports, body, expected = [], [], []
    for block in blocks[2:]:
        lines = block.splitlines()
        if 'import Liquid' not in lines:
            raise ValueError('Every runnable README example must import Liquid')
        before = len(expected)
        imports.extend(line for line in lines if line.startswith('import '))
        code = [line for line in lines if not line.startswith('import ')]
        for line in code:
            if re.match(r'\s*print\(', line):
                match = re.fullmatch(r'\s*print\(.+\)\s+// (.*)', line)
                if not match:
                    raise ValueError('README print statements need explicit expected stdout')
                expected.append(match.group(1))
        if len(expected) == before:
            raise ValueError('Every runnable README example must demonstrate expected output')
        body.append('        do {\n' + '\n'.join('            ' + line if line else '' for line in code).strip('\n') + '\n        }')
    if not expected or 'import Liquid' not in imports:
        raise ValueError('README has no executable Liquid output examples')
    source = '// SPDX-License-Identifier: Apache-2.0\n// Generated from README Swift fences; regenerate with Scripts/documentation_catalog.py.\n'
    source += '\n'.join(dict.fromkeys(imports)) + '\n\n@main\nstruct LiquidREADMEConsumer {\n    static func main() async throws {\n'
    source += '\n\n'.join(body) + '\n    }\n}\n'
    return source, len(blocks) - 2, '\n'.join(expected) + '\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write-readme-examples', action='store_true', required=True)
    parser.parse_args()
    source, count, _ = readme_examples((ROOT / 'README.md').read_text())
    (ROOT / EXAMPLE).write_text(source)
    print(f'Wrote {count} README examples to {EXAMPLE}')
