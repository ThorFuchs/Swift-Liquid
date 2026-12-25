#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Adapted from Swift-JSON's package_cli.py; Copyright 2026 Thor Fuchs.
"""Build the `liquid` program for this machine and pack it for people without Swift.

The archive holds the program and the licenses of everything linked into it. On Linux
the Swift runtime is linked in; build on the oldest system the program should run on,
because it needs at least that system's glibc.
"""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
# The program's name in its macOS code signature.
IDENTIFIER = 'io.github.thorfuchs.swift-liquid'
# The newest glibc symbol version the Linux programs may need (RHEL 9, Ubuntu 22.04, Debian 12).
MAXIMUM_GLIBC = (2, 34)


def target():
    system = {'Darwin': 'macos', 'Linux': 'linux'}[platform.system()]
    return system, {'aarch64': 'arm64'}.get(platform.machine(), platform.machine())


def build(system, scratch):
    command = ['swift', 'build', '-c', 'release', '--product', 'liquid', '--scratch-path', str(scratch),
               '--force-resolved-versions']
    if system == 'linux':
        command.append('--static-swift-stdlib')
    subprocess.run(command, cwd=ROOT, check=True)
    return Path(subprocess.check_output([*command, '--show-bin-path'], cwd=ROOT, text=True).strip())


def release_version(program):
    text = subprocess.check_output([str(program), '--version'], text=True)
    match = re.fullmatch(r'Swift-Liquid ([0-9A-Za-z.\-]+)\n', text)
    if not match:
        raise SystemExit('Unexpected version output: ' + text)
    return match[1]


def glibc_needed(program):
    table = subprocess.check_output(['objdump', '-T', str(program)], text=True)
    return max(tuple(map(int, version.split('.'))) for version in re.findall(r'GLIBC_([0-9.]+)', table))


def stage(system, products, checkouts, directory):
    """Lay out the archive and return facts about the program."""
    program = directory / 'bin/liquid'
    program.parent.mkdir(parents=True)
    shutil.copy2(products / 'liquid', program)
    subprocess.run(['strip', *(['-x'] if system == 'macos' else []), str(program)], check=True)
    facts = {}
    if system == 'macos':
        # strip invalidates the linker's ad hoc signature, without which arm64 refuses to run it.
        # The hardened runtime is what notarization requires, so the install test covers it.
        subprocess.run(['codesign', '--force', '--sign', '-', '--identifier', IDENTIFIER,
                        '--options', 'runtime', str(program)], check=True)
        facts['signature'] = 'ad hoc; Scripts/notarize_cli.py signs it for a release'
    else:
        glibc = glibc_needed(program)
        if glibc > MAXIMUM_GLIBC:
            raise SystemExit('The program needs glibc %d.%d; build it on an older system' % glibc)
        facts['glibc'] = '%d.%d' % glibc
    if str(ROOT).encode() in program.read_bytes():
        raise SystemExit('The program contains the path of this checkout')
    for name in ['LICENSE', 'NOTICE', 'THIRD_PARTY_NOTICES.md']:
        shutil.copyfile(ROOT / name, directory / name)
    for name in ['RhoeLiquid', 'RubyDate']:
        shutil.copytree(ROOT / 'Licenses' / name, directory / 'Licenses' / name)
    if system == 'linux':  # Linked in with Foundation.
        shutil.copytree(ROOT / 'Licenses/ICU', directory / 'Licenses/ICU')
    dependency = checkouts / 'Swift-JSON'
    for name in ['LICENSE', 'NOTICE', 'THIRD_PARTY_NOTICES.md', 'Licenses/Unicode-3.0.txt',
                 'Licenses/RhoeJSON/LICENSE', 'Licenses/RhoeJSON/NOTICE']:
        path = directory / 'Licenses/Swift-JSON' / name
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(dependency / name, path)
    return facts


def archive(directory, destination):
    """The same files always give the same bytes: sorted, without times or owners."""
    with destination.open('wb') as stream, \
            gzip.GzipFile(fileobj=stream, mode='wb', filename='', mtime=0, compresslevel=9) as zipped, \
            tarfile.open(fileobj=zipped, mode='w', format=tarfile.GNU_FORMAT) as tar:
        for path in sorted(directory.rglob('*')):
            if path.is_symlink():
                raise SystemExit('Unexpected link ' + str(path))
            if not path.is_file():
                continue
            data = path.read_bytes()
            entry = tarfile.TarInfo(directory.name + '/' + path.relative_to(directory).as_posix())
            entry.size, entry.mode = len(data), 0o755 if path.parent.name == 'bin' else 0o644
            tar.addfile(entry, io.BytesIO(data))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--output', type=Path, default=ROOT / 'Artifacts/cli-programs')
    parser.add_argument('--scratch-path', type=Path, default=ROOT / '.build/cli-program-build')
    arguments = parser.parse_args()
    system, architecture = target()
    arguments.output.mkdir(parents=True, exist_ok=True)
    products = build(system, arguments.scratch_path)
    with tempfile.TemporaryDirectory(prefix='swift-liquid-package-') as temporary:
        name = f"swift-liquid-{release_version(products / 'liquid')}-{system}-{architecture}"
        directory = Path(temporary) / name
        facts = stage(system, products, arguments.scratch_path / 'checkouts', directory)
        destination = arguments.output / (name + '.tar.gz')
        archive(directory, destination)
    digest = hashlib.sha256(destination.read_bytes()).hexdigest()
    (arguments.output / (name + '.tar.gz.sha256')).write_text(digest + '  ' + destination.name + '\n')
    print(json.dumps({'archive': destination.name, 'sha256': digest, 'bytes': destination.stat().st_size, **facts}, indent=2))


if __name__ == '__main__':
    main()
