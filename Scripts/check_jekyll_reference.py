#!/usr/bin/env python3
"""Regenerates the Jekyll reference fixtures and checks them against the committed ones.

The Jekyll profile (ADR-0002) is checked against fixtures rendered by pinned Ruby
environments in Tools/JekyllReference. This script installs each locked bundle into a
directory outside Git, renders Tools/JekyllReference/Cases.json and compares the output
byte for byte with Tests/LiquidJekyllTests/Fixtures. With --write it replaces the
committed fixtures and the manifest instead.

    python3 Scripts/check_jekyll_reference.py --bundle-path ~/.cache/liquid-jekyll-bundle
    python3 Scripts/check_jekyll_reference.py --bundle-path ... --write
"""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'Tools/JekyllReference'
FIXTURES = ROOT / 'Tests/LiquidJekyllTests/Fixtures'
MANIFEST = FIXTURES / 'JekyllReference.json'
ENVIRONMENTS = ['jekyll-4.4.1', 'github-pages-233']
MARKDOWN = 'markdownify-github-pages-233'


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def outcome(case):
    return case['output'] if 'output' in case else {'error': case['error']}


def bundle_environment(environment, bundle_path):
    return dict(os.environ, LANG='C.UTF-8', LC_ALL='C.UTF-8', TZ='UTC',
                BUNDLE_GEMFILE=str(TOOL / f'{environment}.gemfile'),
                BUNDLE_PATH=str(bundle_path), BUNDLE_FROZEN='true')


def render(environment, bundle_path, output):
    env = bundle_environment(environment, bundle_path)
    subprocess.run(['bundle', 'install', '--quiet'], env=env, check=True, cwd=TOOL)
    subprocess.run(['bundle', 'exec', 'ruby', '-W0', str(TOOL / 'generate.rb'), environment,
                    str(TOOL / 'Cases.json'), str(output)], env=env, check=True, cwd=TOOL)


def render_markdown(bundle_path, output):
    env = bundle_environment('github-pages-233', bundle_path)
    subprocess.run(['bundle', 'exec', 'ruby', '-W0', str(TOOL / 'generate_markdown.rb'), str(output)],
                   env=env, check=True, cwd=TOOL)


def manifest(outputs, markdown):
    documents = {name: json.loads(path.read_text()) for name, path in outputs.items()}
    markdown_document = json.loads(markdown.read_text())
    first, second = (documents[name] for name in ENVIRONMENTS)
    second_cases = {case['name']: case for case in second['cases']}
    delta = [case['name'] for case in first['cases']
             if outcome(case) != outcome(second_cases[case['name']])]
    return {
        'description': 'Checksums and summary of the Jekyll reference fixtures (ADR-0002, WP10). '
                       'Regenerate with Scripts/check_jekyll_reference.py --write.',
        'catalog': 'Tools/JekyllReference/Cases.json',
        'catalogSHA256': sha256(TOOL / 'Cases.json'),
        'fixtures': {
            f'{name}.json': {
                'sha256': sha256(path),
                'environment': documents[name]['environment'],
                'cases': len(documents[name]['cases']),
                'errorCases': sorted(case['name'] for case in documents[name]['cases'] if 'error' in case),
            } for name, path in outputs.items()
        },
        'markdownify': {
            'file': f'{MARKDOWN}.json',
            'sha256': sha256(markdown),
            'environment': markdown_document['environment'],
            'sources': markdown_document['sources'],
            'cases': len(markdown_document['cases']),
            'rougeLexerNames': len(markdown_document['rougeLexerNames']),
        },
        'githubPagesDelta': {
            'description': f'Cases whose outcome differs between {ENVIRONMENTS[0]} and {ENVIRONMENTS[1]}.',
            'cases': delta,
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--bundle-path', type=Path, required=True,
                        help='where Bundler installs the pinned gems; must be outside the repository')
    parser.add_argument('--output', type=Path, help='directory for regenerated fixtures (default: temporary)')
    parser.add_argument('--write', action='store_true', help='replace the committed fixtures and manifest')
    args = parser.parse_args()
    bundle_path = args.bundle_path.expanduser().resolve()
    if bundle_path == ROOT or ROOT in bundle_path.parents:
        raise SystemExit('--bundle-path must be outside the repository')

    with tempfile.TemporaryDirectory() as scratch:
        output = (args.output or Path(scratch)).resolve()
        output.mkdir(parents=True, exist_ok=True)
        outputs = {name: output / f'{name}.json' for name in ENVIRONMENTS}
        for name, path in outputs.items():
            render(name, bundle_path, path)
        markdown = output / f'{MARKDOWN}.json'
        render_markdown(bundle_path, markdown)
        expected_manifest = json.dumps(manifest(outputs, markdown), indent=2, ensure_ascii=False) + '\n'
        files = dict(outputs, **{MARKDOWN: markdown})

        if args.write:
            FIXTURES.mkdir(parents=True, exist_ok=True)
            for name, path in files.items():
                (FIXTURES / path.name).write_bytes(path.read_bytes())
            MANIFEST.write_text(expected_manifest)
            print(f'Wrote {len(files)} fixtures and {MANIFEST.relative_to(ROOT)}')
            return 0

        failures = []
        for name, path in files.items():
            committed = FIXTURES / path.name
            if not committed.exists():
                failures.append(f'missing {committed.relative_to(ROOT)}')
            elif committed.read_bytes() != path.read_bytes():
                failures.append(f'{committed.relative_to(ROOT)} differs from the regenerated {path}')
        if not MANIFEST.exists() or MANIFEST.read_text() != expected_manifest:
            failures.append(f'{MANIFEST.relative_to(ROOT)} is missing or out of date')
        for failure in failures:
            print(f'error: {failure}', file=sys.stderr)
        if failures:
            return 1
        counts = ', '.join(f'{name}: {len(json.loads(path.read_text())["cases"])} cases' for name, path in files.items())
        print(f'Jekyll reference fixtures reproduce byte for byte ({counts})')
        return 0


if __name__ == '__main__':
    sys.exit(main())
