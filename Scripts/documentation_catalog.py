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
BASELINE = Path('Documentation/PublicAPI-4.0.0.json')
BASELINE_SHA256 = '5612a5de5887e4edae1ca216c8427522294e22b70e69b3c7dd25e9e8a15a0c37'
# The 4.0 API diff is computed against the 3.0.0 release, extracted from the 3.0.0 tag
# (8a5d7eb) with Swift 6.4.2. 3.0.0 kept every 1.3.0 declaration (Documentation/PublicAPI-1.3.0.json
# remains as the earlier record), so a review against 3.0.0 also covers 1.3.0.
HISTORICAL_BASELINE = Path('Documentation/PublicAPI-3.0.0.json')
HISTORICAL_BASELINE_SHA256 = 'a8acf722f76203ed022e11e75b13705e24112dcb3f1c4399ef140d4f0275e580'
API_DIFF = Path('Documentation/Releases/4.0-API-Diff.md')
LATER_DEPRECATION = 'Removed in 5.0.'
# Reviewed 5.0 removals of 4.0.0 declarations (#97). Each entry names the exact 4.0.0
# declaration that 5.0 removes. Everything else published in 4.0.0 must stay unchanged.
REMOVALS = Path('Documentation/PublicAPI-5.0-Removals.json')
# Reviewed 4.0 breaks of the 3.0.0 API. Every 3.0.0 declaration that 4.0 removes or
# changes needs an entry naming its exact 3.0.0 declaration, its exact 4.0 replacement
# and the approving decision. A missing, stale or mismatched entry fails the docs lane.
REVIEWED_BREAKS = {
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
    's:6Liquid0A10HostObjectV_11numberValueACSS_Sitcfc': {
        'declaration': 'init(_ name: String, numberValue: Int)',
        'replacement': 's:6Liquid0A10HostObjectV_11numberValueACSS_s5Int64Vtcfc',
        'replacementDeclaration': 'init(_ name: String, numberValue: Int64)',
        'decision': 'ADR-0003 (D7, WP14): platform-independent Int64 integer domain',
    },
    's:6Liquid0A12HostIndexKeyO7integeryACSicACmF': {
        'declaration': 'case integer(Int)',
        'replacement': 's:6Liquid0A12HostIndexKeyO7integeryACs5Int64VcACmF',
        'replacementDeclaration': 'case integer(Int64)',
        'decision': 'ADR-0003 (D7, WP14): platform-independent Int64 integer domain',
    },
    's:6Liquid0A8HostNodeV12integerValue10propertiesACSi_SayAA0abC8PropertyVGtcfc': {
        'declaration': 'init(integerValue: Int, properties: [LiquidHostNodeProperty] = [])',
        'replacement': 's:6Liquid0A8HostNodeV12integerValue10propertiesACs5Int64V_SayAA0abC8PropertyVGtcfc',
        'replacementDeclaration': 'init(integerValue: Int64, properties: [LiquidHostNodeProperty] = [])',
        'decision': 'ADR-0003 (D7, WP14): platform-independent Int64 integer domain',
    },    's:6Liquid0A16ExtensionProfileO': {
        'declaration': 'enum LiquidExtensionProfile',
        'replacement': 's:6Liquid0A16ExtensionProfileV',
        'replacementDeclaration': 'struct LiquidExtensionProfile',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A16ExtensionProfileO14closedSystemV1yA2CmF': {
        'declaration': 'case closedSystemV1',
        'replacement': 's:6Liquid0A16ExtensionProfileV14closedSystemV1ACvpZ',
        'replacementDeclaration': 'static let closedSystemV1: LiquidExtensionProfile',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A16ExtensionProfileO8standardyA2CmF': {
        'declaration': 'case standard',
        'replacement': 's:6Liquid0A16ExtensionProfileV8standardACvpZ',
        'replacementDeclaration': 'static let standard: LiquidExtensionProfile',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A6EngineV19inspectDependencies_8registry16extensionProfile14analysisLimitsAA0A20DependencyInspectionVAA0A8TemplateV_AA0aL8RegistryVAA0a9ExtensionG0OAA0ajI0VtKF': {
        'declaration': 'func inspectDependencies(_ template: LiquidTemplate, registry: LiquidTemplateRegistry, extensionProfile: LiquidExtensionProfile, analysisLimits: LiquidDependencyLimits = .default) throws -> LiquidDependencyInspection',
        'replacement': 's:6Liquid0A6EngineV19inspectDependencies_8registry16extensionProfile14analysisLimitsAA0A20DependencyInspectionVAA0A8TemplateV_AA0aL8RegistryVAA0a9ExtensionG0VAA0ajI0VtKF',
        'replacementDeclaration': 'func inspectDependencies(_ template: LiquidTemplate, registry: LiquidTemplateRegistry, extensionProfile: LiquidExtensionProfile, analysisLimits: LiquidDependencyLimits = .default) throws -> LiquidDependencyInspection',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A6EngineV7compile_10syntaxMode16extensionProfileAA0A8TemplateVSS_AA0a6SyntaxE0OAA0a9ExtensionG0OtKF': {
        'declaration': 'func compile(_ source: String, syntaxMode: LiquidSyntaxMode = .lax, extensionProfile: LiquidExtensionProfile = .standard) throws -> LiquidTemplate',
        'replacement': 's:6Liquid0A6EngineV7compile_10syntaxMode16extensionProfileAA0A8TemplateVSS_AA0a6SyntaxE0OAA0a9ExtensionG0VtKF',
        'replacementDeclaration': 'func compile(_ source: String, syntaxMode: LiquidSyntaxMode = .lax, extensionProfile: LiquidExtensionProfile = .standard) throws -> LiquidTemplate',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A8TemplateV16extensionProfileAA0a9ExtensionD0Ovp': {
        'declaration': 'let extensionProfile: LiquidExtensionProfile',
        'replacement': 's:6Liquid0A8TemplateV16extensionProfileAA0a9ExtensionD0Vvp',
        'replacementDeclaration': 'let extensionProfile: LiquidExtensionProfile',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
    's:6Liquid0A8TemplateV_10syntaxMode16extensionProfile6limitsACSS_AA0a6SyntaxD0OAA0a9ExtensionF0OAA0A6LimitsVtKcfc': {
        'declaration': 'init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax, extensionProfile: LiquidExtensionProfile, limits: LiquidLimits = .default) throws',
        'replacement': 's:6Liquid0A8TemplateV_10syntaxMode16extensionProfile6limitsACSS_AA0a6SyntaxD0OAA0a9ExtensionF0VAA0A6LimitsVtKcfc',
        'replacementDeclaration': 'init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax, extensionProfile: LiquidExtensionProfile, limits: LiquidLimits = .default) throws',
        'decision': 'ADR-0002 (maintainer, 2026-12-16): extensible LiquidExtensionProfile struct before 4.0.0',
    },
}


def canonical_identifier(identifier):
    """Spell `Date` as macOS mangles it. Linux Foundation re-exports it from
    FoundationEssentials, which changes the precise identifier but not the API."""
    return identifier.replace('20FoundationEssentials4DateV', '10Foundation4DateV')


def declaration_text(symbol):
    return ''.join(f['spelling'] for f in symbol['declarationFragments'])


def same_declaration(identifier, published, current):
    """Exact equality, with three reviewed exceptions. Swift 6.4's symbol graph prints the
    stored `LiquidLimits.nestingDepth` (which has observers) with explicit accessors.
    4.1 marks the async render entry points `@concurrent` (#91): without
    `NonisolatedNonsendingByDefault` they already ran on the concurrent executor, so the
    attribute keeps source and behavior unchanged and only fixes it for the future default.
    4.3 marks the open public enums `@nonexhaustive(warn)` (SE-0487, the 5.0 migration step
    approved 2026-12-27): it only adds a warning to exhaustive switches in client packages."""
    if published == current:
        return True
    if current.startswith('@nonexhaustive(warn) ') and current[len('@nonexhaustive(warn) '):] == published:
        return True
    if current.startswith('@concurrent ') and ' async ' in current + ' ' and current[len('@concurrent '):] == published:
        return True
    # 5.0 opens public enums with SE-0487 `@nonexhaustive` (#98): clients outside the package
    # need `@unknown default`, which is the reviewed 5.0 break; the cases are unchanged.
    for attribute in ('@nonexhaustive ', '@nonexhaustive(warn) '):
        if current.startswith(attribute) and current[len(attribute):] == published and ' enum ' in ' ' + published:
            return True
    stored, accessors = 'var nestingDepth: Int', 'var nestingDepth: Int { get set }'
    return identifier == 's:6Liquid0A6LimitsV12nestingDepthSivp' and {published, current} == {stored, accessors}


def is_deprecated(symbol):
    return any(a.get('isUnconditionallyDeprecated') or 'deprecated' in a for a in symbol.get('availability', []))


def extension_graphs(graph):
    """Liquid's extensions of other modules' types, such as `JSON.init(_:limits:)`."""
    return sorted(graph.parent.glob('Liquid@*.symbols.json'))


def public_symbols(graph, root=ROOT):
    data = json.loads(graph.read_text())
    if data.get('module', {}).get('name') != 'Liquid':
        raise ValueError('Expected the Liquid compiler symbol graph')
    entries = list(data['symbols'])
    for extension in extension_graphs(graph):
        extra = json.loads(extension.read_text())
        if extra.get('module', {}).get('name') != 'Liquid':
            raise ValueError('Expected a Liquid extension symbol graph: ' + extension.name)
        entries += extra['symbols']
    symbols = {}
    for symbol in entries:
        location = symbol.get('location')
        if not location or symbol['kind']['identifier'] == 'swift.extension':
            continue  # Compiler synthesis and extension containers are not authored declarations.
        source = Path(unquote(urlparse(location['uri']).path)).resolve()
        relative = source.relative_to(root.resolve())
        if relative.parts[:2] != ('Sources', 'Liquid') or not source.is_file():
            raise ValueError('Public declaration outside Liquid sources: ' + str(relative))
        if symbol['accessLevel'] != 'public':
            raise ValueError('Non-public declaration in public graph')
        symbol['identifier']['precise'] = canonical_identifier(symbol['identifier']['precise'])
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


def verify_public_baseline(symbols, baseline, removals=None):
    """Published declarations must stay unchanged; compatible additions are allowed.
    A declaration may disappear only when `removals` names its exact published text."""
    declarations = baseline.get('declarations', [])
    if not declarations or len({s['identifier'] for s in declarations}) != len(declarations):
        raise ValueError('Empty or duplicate published public API baseline')
    removals = removals or {}
    current = {s['identifier']['precise']: declaration_text(s) for s in symbols}
    published = {s['identifier']: s for s in declarations}
    errors, removed = [], []
    for identifier, entry in removals.items():
        if identifier not in published or published[identifier]['declaration'] != entry['declaration']:
            errors.append(identifier + ': reviewed removal does not name a published declaration')
        elif identifier in current:
            errors.append('.'.join(published[identifier]['path']) + ': reviewed removal is stale')
    for symbol in declarations:
        label = '.'.join(symbol['path'])
        if symbol['identifier'] not in current:
            if symbol['identifier'] in removals:
                removed.append(label + ': ' + symbol['declaration'])
            else:
                errors.append(label + ': published declaration removed')
        elif not same_declaration(symbol['identifier'], symbol['declaration'], current[symbol['identifier']]):
            errors.append(label + ': published declaration changed')
    return {'baselineRelease': baseline['release'], 'baselineCommit': baseline['commit'],
            'baselineDeclarations': len(declarations), 'currentDeclarations': len(symbols),
            'reviewedRemovals': sorted(removed), 'errors': errors}


def api_diff(symbols, historical, reviewed=REVIEWED_BREAKS, removed=None):
    """The 4.0 API relative to 3.0.0: additions, deprecations and reviewed breaks.
    `removed` holds the reviewed removals of a later major release; the frozen 4.0 record
    skips them instead of reporting them as unreviewed 4.0 breaks, keeps listing a
    removed declaration that 4.0 itself deprecated (`deprecatedIn: 4.0`), and keeps a
    removed declaration that 4.0 added among the additions."""
    removed = removed or {}
    current = {s['identifier']['precise']: s for s in symbols}
    published = {s['identifier']: s for s in historical['declarations']}
    errors, breaks = [], []
    for identifier, entry in reviewed.items():
        if identifier not in published or published[identifier]['declaration'] != entry['declaration']:
            errors.append(identifier + ': reviewed break does not name a published declaration')
    replacements = set()
    for identifier, symbol in published.items():
        label = '.'.join(symbol['path'])
        now = current.get(identifier)
        if not now and identifier in removed and identifier not in reviewed:
            continue
        if now and same_declaration(identifier, symbol['declaration'], declaration_text(now)):
            if identifier in reviewed:
                errors.append(label + ': reviewed break is stale')
            continue
        entry = reviewed.get(identifier)
        if not entry:
            errors.append(label + (': published declaration changed' if now else ': published declaration removed') + ' without a reviewed break')
            continue
        replacement = current.get(entry['replacement'])
        if now or not replacement or declaration_text(replacement) != entry['replacementDeclaration']:
            errors.append(label + ': reviewed replacement absent or changed')
            continue
        replacements.add(entry['replacement'])
        breaks.append({'path': label, 'from': entry['declaration'], 'to': entry['replacementDeclaration'],
                       'decision': entry['decision']})
    additions = [{'path': '.'.join(s['pathComponents']), 'declaration': declaration_text(s)}
                 for i, s in current.items() if i not in published and i not in replacements]
    # A declaration that 4.0 added and a later major release removed stays a 4.0 addition.
    additions += [{'path': '.'.join(r['path']), 'declaration': r['declaration']}
                  for i, r in removed.items() if i not in current and i not in published and i not in replacements]
    # The 4.0 record is frozen. Deprecations made after 4.0.0 carry the 5.0 removal note in
    # their message (#90) and are reported separately as laterDeprecations.
    later = lambda s: any(LATER_DEPRECATION in (a.get('message') or '') for a in s.get('availability', []))
    entry = lambda s: {'path': '.'.join(s['pathComponents']), 'declaration': declaration_text(s),
                       'renamed': next((a.get('renamed') for a in s.get('availability', []) if a.get('renamed')), None)}
    deprecations = [entry(s) for s in symbols if is_deprecated(s) and not later(s)]
    deprecations += [{'path': '.'.join(r['path']), 'declaration': r['declaration'], 'renamed': r.get('replacement')}
                     for i, r in removed.items() if r.get('deprecatedIn') == '4.0' and i not in current]
    later_deprecations = [entry(s) for s in symbols if is_deprecated(s) and later(s)]
    key = lambda item: (item['path'], item['declaration' if 'declaration' in item else 'from'])
    return {'from': historical['release'], 'breaks': sorted(breaks, key=key),
            'additions': sorted(additions, key=key), 'deprecations': sorted(deprecations, key=key),
            'laterDeprecations': sorted(later_deprecations, key=key), 'errors': errors}


def api_diff_markdown(diff):
    """The reviewed diff document. Behavior changes live in the migration guide."""
    def code(text):
        return '`` ' + text + ' ``' if '`' in text else '`' + text + '`'
    lines = ['# Swift-Liquid 4.0 public API diff', '',
             'Generated by `python3 -B Scripts/documentation_catalog.py --write-api-baseline` from the',
             'authored public declarations of the `Liquid` module, compared with the pinned ' + diff['from'],
             'baseline. The documentation lane fails when this file is stale. Behavior changes that keep',
             'their declarations are described in the [4.0 migration guide](4.0-Migration.md).', '',
             f"Summary: {len(diff['breaks'])} reviewed breaks, {len(diff['deprecations'])} deprecation(s), "
             f"{len(diff['additions'])} additions.", '', '## Reviewed breaks', '',
             '| Declaration | ' + diff['from'] + ' | 4.0 | Decision |', '| --- | --- | --- | --- |']
    lines += [f"| {code(b['path'])} | {code(b['from'])} | {code(b['to'])} | {b['decision']} |" for b in diff['breaks']]
    lines += ['', '## Deprecations', '', '| Declaration | Replacement |', '| --- | --- |']
    lines += [f"| {code(d['path'])}: {code(d['declaration'])} | {code(d['renamed']) if d['renamed'] else 'none'} |"
              for d in diff['deprecations']]
    lines += ['', '## Additions', '', '| Declaration | Signature |', '| --- | --- |']
    lines += [f"| {code(a['path'])} | {code(a['declaration'])} |" for a in diff['additions']]
    return '\n'.join(lines) + '\n'


def baseline_document(symbols, release, commit, graph_sha256):
    return {'schemaVersion': 1, 'release': release, 'commit': commit, 'sourceGraphSHA256': graph_sha256,
            'policy': 'Authored public declarations only; compiler synthesis and extension containers excluded. '
                      'Date identifiers use the Foundation (macOS) mangling on every platform. Compatible '
                      'additions are allowed; published declarations must remain unchanged.',
            'declarations': [{'identifier': s['identifier']['precise'], 'path': s['pathComponents'],
                              'declaration': declaration_text(s)} for s in symbols]}


def pinned(path, digest, label):
    raw = (ROOT / path).read_bytes()
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError('Published ' + label + ' API baseline changed')
    return json.loads(raw)


def published_baseline():
    return pinned(BASELINE, BASELINE_SHA256, '4.0.0')


def reviewed_removals():
    """The reviewed 5.0 removals, keyed by precise identifier."""
    data = json.loads((ROOT / REMOVALS).read_text())
    entries = data.get('removals', [])
    if len({e['identifier'] for e in entries}) != len(entries):
        raise ValueError('Duplicate reviewed removal')
    for entry in entries:
        if not entry.get('issue', '').strip():
            raise ValueError(entry['identifier'] + ': reviewed removal needs an issue')
    return {e['identifier']: e for e in entries}


def historical_baseline():
    return pinned(HISTORICAL_BASELINE, HISTORICAL_BASELINE_SHA256, '3.0.0')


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
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--write-readme-examples', action='store_true')
    mode.add_argument('--write-api-baseline', metavar='GRAPH', type=Path,
                      help='write the 4.0.0 baseline and API diff from a Liquid.symbols.json graph')
    parser.add_argument('--commit', help='source commit the graph was built from')
    arguments = parser.parse_args()
    if arguments.write_readme_examples:
        source, count, _ = readme_examples((ROOT / 'README.md').read_text())
        (ROOT / EXAMPLE).write_text(source)
        print(f'Wrote {count} README examples to {EXAMPLE}')
    else:
        if not arguments.commit:
            parser.error('--write-api-baseline requires --commit')
        symbols = public_symbols(arguments.write_api_baseline)
        diff = api_diff(symbols, historical_baseline())
        if diff['errors']:
            raise SystemExit('Unreviewed 3.0.0 changes: ' + repr(diff['errors']))
        digest = hashlib.sha256(arguments.write_api_baseline.read_bytes()).hexdigest()
        document = baseline_document(symbols, '4.0.0', arguments.commit, digest)
        raw = (json.dumps(document, indent=2, ensure_ascii=False) + '\n').encode()
        (ROOT / BASELINE).write_bytes(raw)
        (ROOT / API_DIFF).write_text(api_diff_markdown(diff))
        print(f'Wrote {len(symbols)} declarations to {BASELINE} (sha256 {hashlib.sha256(raw).hexdigest()}) and {API_DIFF}')
