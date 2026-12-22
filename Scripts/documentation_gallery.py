#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run the documentation site's examples with the documented Swift Liquid source.

The examples live in the tooling checkout (Examples/SiteGallery). They are built
against the documented package source, which is the tooling checkout itself for
the docs lane and a release tag's checkout for a release site. Every example's
stdout and every CLI command's output must equal the text kept in
Examples/SiteGallery/Expected; a difference fails the build.

    python3 -B Scripts/documentation_gallery.py                  # check
    python3 -B Scripts/documentation_gallery.py --write-expected # after editing an example
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = 'Documentation/Site/site.json'
SNIPPET = re.compile(r'^[ \t]*// site:begin ([a-z0-9-]+)\n(.*?)^[ \t]*// site:end \1\n', re.M | re.S)
PATH_DEPENDENCY = 'path: "../.."'


class GalleryError(ValueError):
    pass


def load_config(tooling=ROOT):
    return json.loads((tooling / CONFIG).read_text())


def snippets(text):
    """Code between `// site:begin NAME` and `// site:end NAME`, dedented."""
    found = {}
    for match in SNIPPET.finditer(text):
        name, body = match.group(1), match.group(2)
        if name in found:
            raise GalleryError('Duplicate snippet ' + name)
        lines = body.rstrip('\n').split('\n')
        indents = [len(line) - len(line.lstrip(' ')) for line in lines if line.strip()]
        cut = min(indents) if indents else 0
        found[name] = '\n'.join(line[cut:] for line in lines)
    markers = re.findall(r'^[ \t]*// site:(begin|end) ', text, re.M)
    if markers.count('begin') != len(found) or markers.count('end') != len(found):
        raise GalleryError('Unbalanced site snippet markers')
    return found


def expected_name(kind, identifier):
    return (identifier if kind == 'example' else 'cli-' + identifier) + '.txt'


def compare(kind, identifier, actual, expected_dir):
    path = expected_dir / expected_name(kind, identifier)
    if not path.is_file():
        raise GalleryError(f'No expected output for {kind} {identifier}: {path.name}; run documentation_gallery.py --write-expected')
    expected = path.read_text(encoding='utf-8')
    if actual != expected:
        raise GalleryError(f'Output of {kind} {identifier} differs from {path.name} (output drift); '
                           'review the change and run documentation_gallery.py --write-expected')


def swift_command():
    return ['xcrun', 'swift'] if sys.platform == 'darwin' else ['swift']


def run(command, cwd, env=None, check=True):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)
    if check and result.returncode:
        raise GalleryError(f'{shlex.join(str(c) for c in command)} failed ({result.returncode}): '
                           + (result.stderr or result.stdout)[-2000:])
    return result


def prepare_package(tooling, source, work, config):
    """The gallery package, depending on the documented source by path."""
    package = tooling / config['gallery']['package']
    if source.resolve() == tooling.resolve():
        return package
    copy = work / 'SiteGallery'
    if copy.exists():
        shutil.rmtree(copy)
    shutil.copytree(package, copy, ignore=shutil.ignore_patterns('.build', '.swiftpm'))
    manifest = copy / 'Package.swift'
    text = manifest.read_text()
    if text.count(PATH_DEPENDENCY) != 1:
        raise GalleryError('The gallery package must depend on the documented source by ' + PATH_DEPENDENCY)
    manifest.write_text(text.replace(PATH_DEPENDENCY, 'path: ' + json.dumps(str(source.resolve()))))
    # The source's own pins decide the dependency graph of the documented revision.
    shutil.copyfile(source / 'Package.resolved', copy / 'Package.resolved')
    return copy


def run_gallery(tooling=ROOT, source=ROOT, work=None, env=None, swift=None, write_expected=False):
    tooling, source = Path(tooling).resolve(), Path(source).resolve()
    config = load_config(tooling)
    gallery = config['gallery']
    swift = swift or swift_command()
    owned = None
    if work is None:
        owned = tempfile.TemporaryDirectory()
        work = Path(owned.name)
    try:
        package = prepare_package(tooling, source, Path(work), config)
        run(swift + ['build', '--package-path', str(package), '--product', gallery['product']], tooling, env)
        binary = Path(run(swift + ['build', '--package-path', str(package), '--show-bin-path'], tooling, env)
                      .stdout.strip().splitlines()[-1]) / gallery['product']
        run(swift + ['build', '--package-path', str(source), '--product', 'liquid'], source, env)
        cli = Path(run(swift + ['build', '--package-path', str(source), '--show-bin-path'], source, env)
                   .stdout.strip().splitlines()[-1]) / 'liquid'
        version = run([str(cli), '--version'], source, env).stdout.strip()
        inputs, expected_dir = tooling / gallery['inputs'], tooling / gallery['expected']
        code = snippets((tooling / gallery['main']).read_text())
        if 'helpers' not in code:
            raise GalleryError('The gallery program has no helpers snippet')
        examples, commands = {}, {}
        for example in gallery['examples']:
            identifier = example['id']
            folder = inputs / identifier
            if identifier not in code:
                raise GalleryError('No snippet for example ' + identifier)
            for name in example['files']:
                if not (folder / name).is_file():
                    raise GalleryError(f'Example {identifier} lists missing file {name}')
            result = run([str(binary), identifier], folder, env, check=False)
            if result.returncode or result.stderr:
                raise GalleryError(f'Example {identifier} failed ({result.returncode}): {result.stderr[-2000:]}')
            examples[identifier] = {'stdout': result.stdout,
                                    'files': {name: (folder / name).read_text(encoding='utf-8') for name in example['files']}}
        for command in gallery['cli']:
            identifier = command['id']
            result = run([str(cli), *command['args']], inputs / command['folder'], env, check=False)
            if result.returncode != command['exit']:
                raise GalleryError(f'CLI example {identifier} exited {result.returncode}, expected {command["exit"]}: {result.stderr[-2000:]}')
            other = result.stderr if command['stream'] == 'stdout' else result.stdout
            if other:
                raise GalleryError(f'CLI example {identifier} wrote to the wrong stream')
            text = result.stdout if command['stream'] == 'stdout' else result.stderr
            commands[identifier] = {'command': 'liquid ' + shlex.join(command['args']), 'exit': result.returncode,
                                    'stream': command['stream'], 'text': text}
            if 'prefixOf' in command and not examples[command['prefixOf']]['stdout'].startswith(text):
                raise GalleryError(f'CLI example {identifier} differs from the Swift output of {command["prefixOf"]}')
        if write_expected:
            expected_dir.mkdir(exist_ok=True)
            for identifier, value in examples.items():
                (expected_dir / expected_name('example', identifier)).write_text(value['stdout'], encoding='utf-8')
            for identifier, value in commands.items():
                (expected_dir / expected_name('cli', identifier)).write_text(value['text'], encoding='utf-8')
        names = {expected_name('example', i) for i in examples} | {expected_name('cli', i) for i in commands}
        stray = sorted(p.name for p in expected_dir.iterdir() if p.name not in names)
        if stray:
            raise GalleryError('Expected outputs without an example: ' + ', '.join(stray))
        for identifier, value in examples.items():
            compare('example', identifier, value['stdout'], expected_dir)
        for identifier, value in commands.items():
            compare('cli', identifier, value['text'], expected_dir)
        digest = hashlib.sha256(json.dumps({'examples': examples, 'cli': commands, 'snippets': code},
                                           sort_keys=True).encode()).hexdigest()
        return {'liquidVersion': version, 'examples': examples, 'cli': commands, 'snippets': code, 'sha256': digest}
    finally:
        if owned is not None:
            owned.cleanup()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--source', type=Path, default=ROOT, help='documented package checkout (default: this checkout)')
    parser.add_argument('--write-expected', action='store_true', help='record the current outputs as expected')
    args = parser.parse_args(argv)
    try:
        result = run_gallery(source=args.source, write_expected=args.write_expected)
    except GalleryError as error:
        print('error: ' + str(error), file=sys.stderr)
        return 1
    print(f'{len(result["examples"])} gallery examples and {len(result["cli"])} CLI commands match their expected '
          f'output with {result["liquidVersion"]}.')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
