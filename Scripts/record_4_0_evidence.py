#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Record the 4.0 evidence that ADR-0001 requires from fresh lane artifacts.

Run the native and wasi lanes on a clean checkout first:

    python3 -B Scripts/ci.py --lane native
    python3 -B Scripts/ci.py --lane wasi
    python3 -B Scripts/record_4_0_evidence.py

The script copies the receipts, writes a summary of the required JSON tests and
seals the directory with EVIDENCE-MANIFEST.sha256 (and its own checksum).
"""
import hashlib
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / 'Documentation/Releases/4.0-evidence'
ARTIFACTS = ROOT / 'Artifacts'
COPIED = [('native/receipt.json', 'native-receipt.json'),
          ('native/debug-tests.tests.json', 'native-debug-tests.json'),
          ('native/release-tests.tests.json', 'native-release-tests.json'),
          ('wasi/receipt.json', 'wasi-receipt.json'),
          ('wasi/wasi.json', 'wasi-summary.json'),
          ('wasi/release-tests.tests.json', 'wasi-release-tests.json')]
# ADR-0001 "Required evidence for 4.0": requirement -> test functions.
REQUIRED = {
    'Int64 endpoints, neighbours and integers beyond 2^53': [
        'JSONNumberBoundaryTests/int64EndpointsAndTheirNeighbours()',
        'JSONNumberBoundaryTests/integersBeyondTwoToThe53StayExact()',
        'JSONBridgeTests/integersMustFitInt64Exactly()'],
    'Decimal and exponent extremes, underflow, signed zero, every number policy': [
        'JSONNumberBoundaryTests/decimalAndExponentExtremes()',
        'JSONNumberBoundaryTests/signedZeroAndUnderflowKeepTheirSign()',
        'JSONBridgeTests/fractionsAndExponentsBecomeTheNearestFiniteDouble()',
        'JSONContextTests/shortestRoundTripRejectsDecimalsThatADoubleCannotSpell()'],
    'Scalar-distinct and duplicate keys, nesting and byte limits, cancellation': [
        'JSONNumberBoundaryTests/scalarDistinctKeysAreKeptAndExactDuplicatesRejected()',
        'JSONNumberBoundaryTests/nestingAndByteLimitsAreEnforced()',
        'JSONNumberBoundaryTests/cancellationStopsParsing()',
        'JSONBridgeTests/syntaxErrorsCarryOffsetLineAndColumn()'],
    'Round trip of every LiquidValue case': [
        'JSONNumberBoundaryTests/everyLiquidValueCaseRoundTripsUnderEveryPolicy()',
        'JSONBridgeTests/everyLiquidValueCaseRoundTripsThroughJSON()'],
    'Differential against the 3.0 reader': [
        'JSONBridgeTests/newReaderMatchesThe30ReaderOnTheCorpus()'],
}


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    native = json.loads((ARTIFACTS / 'native/receipt.json').read_text())
    wasi = json.loads((ARTIFACTS / 'wasi/receipt.json').read_text())
    for name, receipt in [('native', native), ('wasi', wasi)]:
        if receipt.get('status') != 'passed' or not receipt.get('sourceQualified'):
            raise SystemExit(f'The {name} receipt is not a passed run on a clean, unchanged source')
    if native['sourceRevision'] != wasi['sourceRevision']:
        raise SystemExit('The native and wasi receipts describe different sources')
    if OUTPUT.exists():
        for path in OUTPUT.iterdir():
            if path.name != 'README.md':
                path.unlink()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for source, target in COPIED:
        shutil.copyfile(ARTIFACTS / source, OUTPUT / target)

    summary = {'schemaVersion': 1, 'sourceRevision': native['sourceRevision'],
               'toolchain': native.get('toolchain'), 'requirements': []}
    for profile in ['native-debug-tests.json', 'native-release-tests.json', 'wasi-release-tests.json']:
        functions = json.loads((OUTPUT / profile).read_text())['functions']
        for requirement, tests in REQUIRED.items():
            for test in tests:
                entry = functions.get('LiquidTests.' + test)
                if not entry or not entry.get('completed'):
                    raise SystemExit(f'{test} did not complete in {profile}')
    for requirement, tests in REQUIRED.items():
        summary['requirements'].append({'requirement': requirement, 'tests': tests,
                                        'completedIn': ['native debug', 'native release', 'wasi release (wasmtime)']})
    (OUTPUT / 'json-evidence.json').write_text(json.dumps(summary, indent=2) + '\n')

    files = sorted(p for p in OUTPUT.iterdir() if p.is_file() and not p.name.startswith('EVIDENCE-MANIFEST'))
    manifest = ''.join(f'{sha256(p)}  {p.name}\n' for p in files)
    (OUTPUT / 'EVIDENCE-MANIFEST.sha256').write_text(manifest)
    (OUTPUT / 'EVIDENCE-MANIFEST.sha256.sha256').write_text(
        f"{sha256(OUTPUT / 'EVIDENCE-MANIFEST.sha256')}  EVIDENCE-MANIFEST.sha256\n")
    print(f'Recorded {len(files)} evidence files for {native["sourceRevision"]["commit"]}')


if __name__ == '__main__':
    main()
