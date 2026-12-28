#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build and test one known downstream package against this checkout of Swift-Liquid.

Each downstream package is fetched at a reviewed commit. The tracked source of this
checkout is copied into a directory named `Swift-Liquid` (package identity
`swift-liquid`), and `swift package edit` points the downstream package at that copy,
so its own manifest and version requirement stay untouched. The job reports API or
behavior breaks before a tag; it is not a required check for every pull request.

Usage: python3 -B Scripts/check_downstream.py <name> [--previous]
"""
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
from ci import ROOT, environment, swift

# Reviewed commits. Move a pin forward in its own change after the downstream branch is
# green, and keep the replaced commit in `previous` so an earlier run can be reproduced
# with --previous. Every receipt names the commit it actually checked.
PACKAGES = {
    'content-collections': {
        'repository': 'https://github.com/ThorFuchs/Swift-Content-Collections.git',
        'branch': 'main',
        'commit': '4fce8350d17b4eb87a82ad99f8bef548bce288b4',
        'previous': 'e23fc77ce9483ab7c2792a91da7740c4d942eec3',
    },
    'liquid-vapor': {
        'repository': 'https://github.com/ThorFuchs/Swift-Liquid-Vapor.git',
        'branch': 'main',
        'commit': '9d84bc5f5003b472402e5a435cd7abf18ce94db7',
        'previous': '361aba61f8439002ba98d1b7e77608da17f0617e',
    },
    'liquid-vapor4': {
        'repository': 'https://github.com/ThorFuchs/Swift-Liquid-Vapor.git',
        'branch': 'vapor4',
        'commit': '1eb87d1518034dfa789b9d157bc47d2ffb9963c5',
        'previous': None,
    },
    'liquid-hummingbird': {
        'repository': 'https://github.com/ThorFuchs/Swift-Liquid-Hummingbird.git',
        'branch': 'main',
        'commit': '2ea3b7e71e1987743ab6a69d2856e36a5bcf3270',
        'previous': '9108e23cbaec8bf1a8e11052053292906d877f7c',
    },
    'diagram-engine': {
        'repository': 'https://github.com/ThorFuchs/Swift-Diagram-Engine.git',
        'branch': 'main',
        'commit': 'e05a30b2c0ba4b6a6ad0670e143bca6fefc2bd5d',
        'previous': None,
    },
}


def main(name, previous=False):
    if name not in PACKAGES:
        raise SystemExit(f'Unknown downstream package {name!r}; expected one of {sorted(PACKAGES)}')
    package = dict(PACKAGES[name])
    if previous:
        if not package['previous']:
            raise SystemExit(f'{name} has no previous reviewed commit')
        package['commit'] = package['previous']
    output = ROOT / 'Artifacts' / ('downstream-' + name)
    output.mkdir(parents=True, exist_ok=True)
    receipt = {'schemaVersion': 1, 'status': 'failed', 'package': name, 'repository': package['repository'],
               'branch': package['branch'], 'commit': package['commit'],
               'pin': 'previous' if previous else 'current', 'commands': []}
    try:
        with tempfile.TemporaryDirectory(prefix='swift-liquid-downstream-') as directory:
            workspace = Path(directory)
            env = environment()
            env.update(GIT_TERMINAL_PROMPT='0')
            flags = shlex.split(env.get('LIQUID_SWIFTPM_FLAGS', ''))

            def run(command, label, cwd, check=True):
                result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)
                (output / (label + '.log')).write_text(result.stdout + result.stderr)
                receipt['commands'].append({'name': label, 'command': command, 'exitCode': result.returncode})
                if check and result.returncode:
                    raise RuntimeError(f'{label} failed; inspect its retained log')
                return result

            liquid = workspace / 'Swift-Liquid'
            tracked = subprocess.run(['git', 'ls-files', '-z'], cwd=ROOT, capture_output=True, check=True).stdout
            for path in filter(None, tracked.decode().split('\0')):
                source = ROOT / path
                if source.is_file():
                    (liquid / path).parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(source, liquid / path)
            receipt['liquidRevision'] = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=ROOT,
                                                       capture_output=True, text=True).stdout.strip() or None

            downstream = workspace / 'downstream'
            run(['git', 'init', '--quiet', str(downstream)], 'git-init', workspace)
            run(['git', 'fetch', '--quiet', '--depth', '1', package['repository'], package['commit']], 'git-fetch', downstream)
            run(['git', 'checkout', '--quiet', '--detach', 'FETCH_HEAD'], 'git-checkout', downstream)
            head = run(['git', 'rev-parse', 'HEAD'], 'git-head', downstream).stdout.strip()
            if head != package['commit']:
                raise RuntimeError(f'Fetched {head}, expected reviewed commit {package["commit"]}')

            run(swift() + ['package'] + flags + ['edit', 'swift-liquid', '--path', str(liquid)], 'edit', downstream)
            edited = downstream / 'Packages' / 'swift-liquid'
            if not edited.is_symlink() or edited.resolve() != liquid.resolve():
                raise RuntimeError('The downstream package does not use this checkout of Swift-Liquid')
            dependencies = run(swift() + ['package'] + flags + ['show-dependencies', '--format', 'json'], 'dependencies', downstream)
            (output / 'dependencies.json').write_text(dependencies.stdout)
            run(swift() + ['build', '--build-tests'] + flags, 'build', downstream)
            tests = run(swift() + ['test', '--skip-build'] + flags, 'tests', downstream, check=False)
            summary = [line for line in (tests.stdout + tests.stderr).splitlines() if line.lstrip().startswith(('✔ Test run', '✘ Test run'))]
            receipt['testSummary'] = summary
            if tests.returncode:
                raise RuntimeError('Downstream tests failed; inspect tests.log')
            receipt['status'] = 'passed'
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        receipt['error'] = str(error)
    (output / 'downstream.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps({k: v for k, v in receipt.items() if k != 'commands'}, indent=2))
    return 0 if receipt['status'] == 'passed' else 1


if __name__ == '__main__':
    arguments = sys.argv[1:]
    if len(arguments) not in (1, 2) or (len(arguments) == 2 and arguments[1] != '--previous'):
        raise SystemExit(__doc__.strip().splitlines()[-1])
    raise SystemExit(main(arguments[0], previous=len(arguments) == 2))
