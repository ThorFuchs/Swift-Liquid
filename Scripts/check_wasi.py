#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify Liquid and the liquid CLI on WebAssembly (wasm32-unknown-wasip1), plan WP16.

Installs the pinned Swift WASM SDK (checksum verified by SwiftPM), builds the library and CLI
with warnings as errors, runs CLI smoke cases under a WASI runtime and compares them with the
native CLI's output, then runs the test suite under that runtime and admits it through the
same structured inventory check as the native lanes.

Two runtimes, both recorded in the receipt: `wasmkit`, the interpreter that ships with the
toolchain, runs the CLI comparison; the pinned, checksum-verified `wasmtime` release runs the
test suite (maintainer decision 2026-12-13), because the suite needs a compiling runtime.
"""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
import hashlib
import io
import urllib.request
from ci import ROOT, environment, swift
from test_evidence import qualify

SDK = 'swift-6.4.2-RELEASE_wasm'
SDK_URL = ('https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/'
           'swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz')
SDK_SHA256 = '83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5'
TRIPLE = 'wasm32-unknown-wasip1'
# Swift's default wasm32 shadow stack is too small for the deep-nesting tests: an overflow
# silently corrupts linear memory instead of trapping. 64 MiB covers the native limits.
LINEAR_STACK = ['-Xlinker', '-z', '-Xlinker', 'stack-size=67108864']
INTERPRETER_STACK = str(256 * 1024 * 1024)
WASMTIME_VERSION = '51.0.1'
WASMTIME_URL = (f'https://github.com/bytecodealliance/wasmtime/releases/download/v{WASMTIME_VERSION}/'
                f'wasmtime-v{WASMTIME_VERSION}-x86_64-linux.tar.xz')
WASMTIME_SHA256 = '8c811009ab8a6eb455848db88de26b4f907fda6369327eb8f836e2c1c05f48f8'
# wasmtime's default native stack for wasm frames is too small for the deep-nesting tests.
WASMTIME_STACK = ['-W', 'max-wasm-stack=134217728']

env = environment()
output = ROOT / 'Artifacts/wasi'
output.mkdir(parents=True, exist_ok=True)
scratch = ROOT / '.build/wasi'
receipt = {'schemaVersion': 1, 'status': 'failed', 'sdk': SDK, 'sdkSHA256': SDK_SHA256, 'triple': TRIPLE,
           'commands': []}


def run(command, name, check=True, cwd=ROOT):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)
    (output / (name + '.log')).write_text(result.stdout + result.stderr)
    receipt['commands'].append({'name': name, 'command': command, 'exitCode': result.returncode})
    if check and result.returncode:
        raise RuntimeError(f'{name} failed; see {output / (name + ".log")}')
    return result


def wasmkit():
    # wasmkit ships next to the swift driver in Swift 6.2 and later toolchains.
    driver = shutil.which('swift', path=env.get('PATH'))
    candidate = Path(driver).resolve().parent / 'wasmkit' if driver else None
    return [str(candidate) if candidate and candidate.exists() else 'wasmkit', 'run', '--stack-size', INTERPRETER_STACK]


def wasmtime():
    if sys.platform != 'linux' or os.uname().machine != 'x86_64':
        raise RuntimeError('The pinned wasmtime release is qualified for Linux x86_64 only')
    home = ROOT / '.build/wasi-runtime'
    binary = home / f'wasmtime-v{WASMTIME_VERSION}-x86_64-linux/wasmtime'
    if not binary.exists():
        home.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(WASMTIME_URL, timeout=120) as response:
            archive = response.read()
        if hashlib.sha256(archive).hexdigest() != WASMTIME_SHA256:
            raise RuntimeError('wasmtime archive checksum differs from the pin')
        with tarfile.open(fileobj=io.BytesIO(archive), mode='r:xz') as bundle:
            for member in bundle.getmembers():
                if member.issym() or member.islnk() or Path(member.name).is_absolute() or '..' in Path(member.name).parts:
                    raise RuntimeError(f'Unsafe wasmtime archive entry: {member.name}')
            bundle.extractall(home)
    version = run([str(binary), '--version'], 'wasmtime-version').stdout.strip()
    if not version.startswith(f'wasmtime {WASMTIME_VERSION} '):
        raise RuntimeError(f'Unexpected wasmtime version: {version}')
    receipt['testRuntime'] = {'version': version, 'sha256': WASMTIME_SHA256}
    return [str(binary), 'run', *WASMTIME_STACK]


try:
    if SDK not in run(swift() + ['sdk', 'list'], 'sdk-list').stdout.split():
        run(swift() + ['sdk', 'install', SDK_URL, '--checksum', SDK_SHA256], 'sdk-install')
    common = ['--swift-sdk', SDK, '--scratch-path', str(scratch), *shlex.split(env.get('LIQUID_SWIFTPM_FLAGS', ''))]
    run(swift() + ['build', *common, '-c', 'release', '--product', 'liquid', '-Xswiftc', '-warnings-as-errors'],
        'release-build')
    run(swift() + ['build', *common, '-c', 'release', '--build-tests', '-Xswiftc', '-enable-testing', *LINEAR_STACK],
        'release-test-build')
    bin_path = Path(run(swift() + ['build', *common, '-c', 'release', '--show-bin-path'], 'bin-path')
                    .stdout.strip().splitlines()[-1])
    native_bin = Path(run(swift() + ['build', '--show-bin-path'], 'native-bin-path').stdout.strip().splitlines()[-1])
    run(swift() + ['build', '--product', 'liquid'], 'native-cli-build')
    command_runtime = wasmkit()
    receipt['cliRuntime'] = command_runtime

    # CLI smoke: the WASI CLI must reproduce the native CLI byte for byte.
    with tempfile.TemporaryDirectory(prefix='liquid-wasi-', dir=ROOT / '.build') as directory:
        work = Path(directory)
        (work / 'boundary.liquid').write_text(
            'Hello, {{ name | upcase }}! {{ 2147483647 | plus: 1 }} {{ big | minus: 1 }} '
            '{{ "2040-06-01" | date: "%Y-%m-%d" }} {% for i in (1..3) %}{{ i }}{% endfor %}\n')
        (work / 'data.json').write_text('{"name":"Swift","big":9223372036854775807}\n')
        cases = [['--version'], ['render', 'boundary.liquid', '--data', 'data.json'],
                 ['validate', 'boundary.liquid']]
        smoke = []
        for index, arguments in enumerate(cases):
            native = subprocess.run([str(native_bin / 'liquid'), *arguments], cwd=work, env=env,
                                    capture_output=True, text=True)
            # Preopen '.' so relative CLI paths resolve as they do natively.
            hosted = run(command_runtime + ['--dir', '.', str(bin_path / 'liquid.wasm'), *arguments],
                         f'cli-smoke-{index}', check=False, cwd=work)
            smoke.append({'arguments': arguments, 'nativeExit': native.returncode, 'wasiExit': hosted.returncode,
                          'identical': (native.stdout, native.returncode) == (hosted.stdout, hosted.returncode)})
            if not smoke[-1]['identical']:
                raise RuntimeError(f'WASI CLI differs from native for {arguments}')
        receipt['cliSmoke'] = smoke

    events = output / 'release-tests.events.jsonl'
    events.unlink(missing_ok=True)
    runner = bin_path / 'LiquidTests-test-runner.wasm'
    with tempfile.TemporaryDirectory(prefix='liquid-wasi-tmp-', dir=ROOT / '.build') as guest_tmp:
        # The repository is preopened at its host path so fixtures and the event stream resolve;
        # an isolated directory serves as the guest /tmp. Bundle.main needs an absolute argv[0].
        tests = run(wasmtime() + ['--dir', str(ROOT), '--dir', f'{guest_tmp}::/tmp', '--argv0', str(runner), str(runner),
                                  '--testing-library', 'swift-testing', '--event-stream-version', '0',
                                  '--event-stream-output-path', str(events)], 'release-tests', check=False)
    evidence = qualify(events, ROOT / 'Tests/TestInventory.json', 'full', tests.returncode)
    (output / 'release-tests.tests.json').write_text(json.dumps(evidence, indent=2) + '\n')
    receipt['testLane'] = {k: v for k, v in evidence.items() if k != 'functions'}
    if evidence['status'] != 'passed':
        raise RuntimeError('WASI test suite failed structured admission; see release-tests.tests.json')
    receipt['status'] = 'passed'
except (RuntimeError, OSError, KeyError, ValueError) as error:
    receipt['error'] = str(error)
(output / 'wasi.json').write_text(json.dumps(receipt, indent=2) + '\n')
print(json.dumps({k: v for k, v in receipt.items() if k != 'commands'}, indent=2))
raise SystemExit(0 if receipt['status'] == 'passed' else 1)
