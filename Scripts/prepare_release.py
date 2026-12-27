#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Validate exact-source CI evidence and prepare release assets without publishing."""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import re
import posixpath
import shutil
import subprocess
import tarfile
from ci import ROOT, source_snapshot
from maintenance_evidence import validate as validate_maintenance
from compare_benchmarks import BASELINE, BASELINE_VERSION, COMMON_RECORD_COUNT, HARNESS_SHA256, MANIFEST_SHA256, index_records, comparisons

# Releases the maintainer decided to publish without the two controlled timing lanes.
# Each entry is a single, recorded decision for exactly one version; it is not a policy
# for patch releases. Another version needs its own reviewed change here.
BENCHMARK_WAIVERS = {
    '4.2.1': 'Thorsten Fuchs, 2026-12-27: patch release of the layouts output-origins fix (#142) '
             'published without controlled timing runs',
}
TIMING_LANES = ['performance', 'matched-performance']
WAIVER_NOTE = ('\nNo controlled timing lanes ran for this release (maintainer decision recorded in '
               '`benchmark-waiver.json`); the qualification archive contains no performance measurements '
               'or benchmark review for it.\n')


def benchmark_waiver(version, requested, evidence):
    """Return the recorded waiver for `version`, or None when the release is timed as usual."""
    if not requested:
        return None
    decision = BENCHMARK_WAIVERS.get(version)
    if decision is None:
        raise RuntimeError(f'No recorded benchmark waiver for {version}; run both timing lanes')
    stale = [name for name in ['liquid-performance', 'liquid-matched-performance', 'benchmark-review.json',
                               'benchmark-request.json', 'benchmark-github-run.json', 'confirmatory-benchmark']
             if (evidence / name).exists()]
    if stale:
        raise RuntimeError('A waived release must not carry timing evidence: ' + ', '.join(stale))
    record = {'version': version, 'timingLanes': 'not-run', 'decision': decision}
    (evidence / 'benchmark-waiver.json').write_text(json.dumps(record, indent=2) + '\n')
    return record


def validate_dependency_benchmarks(result):
    if result.get('schemaVersion') != 1 or result.get('operation') != 'dependency-inspection':
        raise RuntimeError('Missing dependency benchmark identity')
    records = result.get('records', [])
    expected = {
        ('shared-diamond', mode): (66, 128, 0, '454aa4f819527175') for mode in ['source', 'parsed']
    } | {('cycle', mode): (129, 129, 128, '33d9c72009eceaa5') for mode in ['source', 'parsed']}
    if len(records) != 4 or {(r['workload'], r['mode']) for r in records} != set(expected):
        raise RuntimeError('Incomplete dependency benchmark modes')
    for record in records:
        shape = (record['nodes'], record['edges'], record['cycleMembers'], record['checksumFNV1a64'])
        if shape != expected[(record['workload'], record['mode'])]:
            raise RuntimeError('Dependency graph shape or checksum changed')
        if (record['samples'], record['warmupSamples'], record['repetitions']) != (25, 10, 20):
            raise RuntimeError('Dependency benchmark sampling changed')
        samples = record.get('nanosecondsPerOperation', [])
        if len(samples) != 25 or any(not 0 < sample < float('inf') for sample in samples):
            raise RuntimeError('Missing dependency benchmark samples')
        ordered = sorted(samples)
        if (record['medianNanoseconds'], record['p95Nanoseconds']) != (ordered[12], ordered[23]):
            raise RuntimeError('Dependency benchmark summary differs from samples')


def validate_timing(evidence, archive_receipt):
    matched_root = evidence / 'liquid-matched-performance'
    comparison_bytes = (matched_root / 'comparison.json').read_bytes()
    matched = json.loads(comparison_bytes)
    if (matched['schemaVersion'] != 4 or matched['baselineVersion'] != BASELINE_VERSION
            or matched['candidateCommit'] != archive_receipt['candidateCommit'] or matched['baselineCommit'] != BASELINE
            or matched['harnessSHA256'] != HARNESS_SHA256 or matched['manifestSHA256'] != MANIFEST_SHA256
            or matched['order'] != ['baseline', 'candidate', 'candidate', 'baseline'] * 3
            or [r['version'] for r in matched['runs']] != matched['order']
            or len(matched['comparisons']) != COMMON_RECORD_COUNT):
        raise RuntimeError('Matched comparison is incomplete or belongs to another candidate')
    common_records = {r['name']: index_records(json.loads((matched_root / r['result']).read_text())) for r in matched['runs']}
    if comparisons(matched['runs'], common_records, ['baseline', 'candidate']) != matched['comparisons']:
        raise RuntimeError('Matched summary differs from retained measurements')
    metrics = matched['metrics']
    if (metrics['candidateCommit'] != matched['candidateCommit'] or metrics['librarySHA256'] != matched['candidateLibrarySHA256']
            or metrics['harnessSHA256'] != matched['metricsHarnessSHA256']
            or metrics['order'] != ['ordinary', 'metrics', 'metrics', 'ordinary'] * 3
            or [r['version'] for r in metrics['runs']] != metrics['order'] or len(metrics['comparisons']) != 24
            or metrics['harnessSHA256'] != hashlib.sha256((ROOT / 'Tools/Benchmarks/Sources/LiquidBenchmarks/main.swift').read_bytes()).hexdigest()):
        raise RuntimeError('Metrics comparison is incomplete or uses another library')
    metric_records = {r['name']: index_records(json.loads((matched_root / r['result']).read_text()), r['version']) for r in metrics['runs']}
    if comparisons(metrics['runs'], metric_records, ['ordinary', 'metrics']) != metrics['comparisons']:
        raise RuntimeError('Metrics summary differs from retained measurements')
    for result in [matched, metrics]:
        if result['reviewThresholdPercent'] != 10 or result['varianceReviewThresholdPercent'] != 10:
            raise RuntimeError('Benchmark review threshold changed')
        flags = [r['name'] + '/' + r['mode'] for r in result['comparisons'] if r['requiresReview']]
        if result['varianceReviewRequired'] != [r['name'] + '/' + r['mode'] for r in result['comparisons'] if r['varianceRequiresReview']]:
            raise RuntimeError('Benchmark variance flags differ from retained comparisons')
        if result['reviewRequired'] != flags:
            raise RuntimeError('Benchmark flag list differs from retained comparisons')
    review = json.loads((evidence / 'benchmark-review.json').read_text())
    if (review['status'] != 'reviewed' or review['releaseQualification'] != 'passed'
            or review['comparisonSHA256'] != hashlib.sha256(comparison_bytes).hexdigest()
            or review['baselineCommit'] != BASELINE or review['candidateLibrarySHA256'] != matched['candidateLibrarySHA256']
            or sorted(review['reviewedCompatibilityFlags']) != sorted(matched['reviewRequired'])
            or sorted(review['reviewedMetricsFlags']) != sorted(metrics['reviewRequired'])
            or sorted(review['reviewedCompatibilityVarianceFlags']) != sorted(matched['varianceReviewRequired'])
            or sorted(review['reviewedMetricsVarianceFlags']) != sorted(metrics['varianceReviewRequired'])):
        raise RuntimeError('Benchmark review is missing, incomplete or belongs to different measurements')
    return matched, metrics


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--version', required=True)
    parser.add_argument('--evidence', type=Path, required=True)
    parser.add_argument('--run-url', required=True)
    parser.add_argument('--benchmark-waiver', action='store_true',
                        help='package a release listed in BENCHMARK_WAIVERS without timing evidence')
    args = parser.parse_args()
    if not re.fullmatch(r'\d+\.\d+\.\d+', args.version):
        raise RuntimeError('Expected a stable semantic version')
    if not re.fullmatch(r'https://github.com/ThorFuchs/Swift-Liquid/actions/runs/\d+', args.run_url):
        raise RuntimeError('Expected this repository\'s qualification run URL')
    if subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT).strip():
        raise RuntimeError('Release packaging requires a clean candidate')
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    tree = subprocess.check_output(['git', 'rev-parse', 'HEAD^{tree}'], cwd=ROOT, text=True).strip()
    evidence = args.evidence.resolve()
    run = json.loads((evidence / 'github-run.json').read_text())
    if run['status'] != 'completed' or run['conclusion'] != 'success' or run['headSha'] != commit or run['url'] != args.run_url:
        raise RuntimeError('GitHub run does not qualify this candidate commit')
    expected_sources = source_snapshot()
    waiver = benchmark_waiver(args.version, args.benchmark_waiver, evidence)
    lanes = ['native', 'safety', 'reference', 'platforms', 'docs', 'performance', 'matched-performance', 'archive', 'installation']
    if waiver:
        lanes = [lane for lane in lanes if lane not in TIMING_LANES]
    for lane in lanes:
        receipt = json.loads((evidence / ('liquid-' + lane) / 'receipt.json').read_text())
        if receipt['status'] != 'passed' or receipt['sources'] != expected_sources:
            raise RuntimeError(f'{lane} is failed or does not match the candidate source inventory')
    if not waiver:
        validate_dependency_benchmarks(json.loads((evidence / 'liquid-performance/dependencies.json').read_text()))
        validate_maintenance(json.loads((evidence / 'liquid-performance/maintenance.json').read_text()))
    archive_root = evidence / 'liquid-archive'
    archive_receipt = json.loads((archive_root / 'archive.json').read_text())
    if not archive_receipt['byteIdenticalRepeatedSourceArchives'] or archive_receipt['cleanNativeQualification'] != 'passed':
        raise RuntimeError('Source archive was not reproducible and cleanly rebuilt')
    inventory = subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).split(b'\0')
    if sorted(archive_receipt['inventory']) != sorted(p.decode() for p in inventory if p):
        raise RuntimeError('Source archive inventory differs from the candidate')
    if set(archive_receipt['assets']) != {'Swift-Liquid-source.tar.gz', 'Liquid.doccarchive.tar.gz'}:
        raise RuntimeError('Unexpected release asset inventory')
    for name, digest in archive_receipt['assets'].items():
        if hashlib.sha256((archive_root / name).read_bytes()).hexdigest() != digest:
            raise RuntimeError(f'Asset checksum mismatch: {name}')
    with tarfile.open(archive_root / 'Swift-Liquid-source.tar.gz') as archive:
        seen = set()
        for member in archive.getmembers():
            if member.issym() or member.islnk() or Path(member.name).is_absolute() or '..' in Path(member.name).parts:
                raise RuntimeError('Unsafe source archive entry')
            if member.isfile():
                if member.name in seen or archive.extractfile(member).read() != (ROOT / member.name).read_bytes():
                    raise RuntimeError(f'Source archive differs: {member.name}')
                seen.add(member.name)
        if seen != set(archive_receipt['inventory']):
            raise RuntimeError('Missing source archive files')
    if not waiver:
        matched, metrics = validate_timing(evidence, archive_receipt)
    output = ROOT / 'Artifacts/release' / args.version
    output.mkdir(parents=True, exist_ok=True)
    assets = {}
    for name in ['Swift-Liquid-source.tar.gz', 'Liquid.doccarchive.tar.gz']:
        shutil.copyfile(archive_root / name, output / name)
        assets[name] = hashlib.sha256((output / name).read_bytes()).hexdigest()
    buffer = io.BytesIO()
    with gzip.GzipFile(fileobj=buffer, filename='', mode='wb', mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode='w') as archive:
            for path in sorted(evidence.rglob('*')):
                if path.is_symlink():
                    raise RuntimeError('Unexpected link in qualification evidence')
                if path.is_file():
                    contents = path.read_bytes()
                    member = tarfile.TarInfo('qualification/' + str(path.relative_to(evidence)))
                    member.size = len(contents); member.mode = 0o644; member.mtime = 0
                    archive.addfile(member, io.BytesIO(contents))
    name = 'Swift-Liquid-qualification.tar.gz'
    (output / name).write_bytes(buffer.getvalue())
    assets[name] = hashlib.sha256(buffer.getvalue()).hexdigest()
    (output / 'SHA256SUMS').write_text(''.join(f'{digest}  {name}\n' for name, digest in sorted(assets.items())))
    notes = (ROOT / 'Documentation/Releases' / (args.version + '.md')).read_text()
    notes = re.sub(r'\]\((\.\./[^)]+)\)', lambda match: '](https://github.com/ThorFuchs/Swift-Liquid/blob/' + commit + '/' + posixpath.normpath('Documentation/Releases/' + match.group(1)) + ')', notes)
    if waiver:
        notes += WAIVER_NOTE
    notes += f'\nQualification: candidate `{commit}`, source tree `{tree}`, tested as `{archive_receipt["candidateCommit"]}`. [Exact-source CI evidence]({args.run_url}).\n'
    (output / 'release-notes.md').write_text(notes)
    manifest = {'version': args.version, 'status': 'prepared-unpublished', 'candidateCommit': commit,
                'qualifiedCommit': archive_receipt['candidateCommit'], 'sourceTree': tree, 'runURL': args.run_url,
                'passedLanes': lanes, 'assets': assets}
    if waiver:
        manifest |= {'benchmarkReviewStatus': 'waived', 'timingLanes': 'not-run', 'benchmarkWaiver': waiver['decision']}
    else:
        manifest |= {'benchmarkReviewStatus': 'reviewed', 'benchmarkReviewRequired': matched['reviewRequired'],
                     'metricsReviewRequired': metrics['reviewRequired']}
    (output / 'release.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(json.dumps(manifest, indent=2))


if __name__ == '__main__':
    main()
