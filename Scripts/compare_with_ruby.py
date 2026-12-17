# SPDX-License-Identifier: Apache-2.0
"""Compare Swift-Liquid with Shopify's Ruby Liquid on one machine.

    python3 -B Scripts/compare_with_ruby.py all --spec-path <liquid-spec> --reference-path <liquid> \
        --machine-label "<machine>"
    python3 -B Scripts/compare_with_ruby.py measure --output Artifacts/ruby-comparison
    python3 -B Scripts/compare_with_ruby.py compatibility --spec-review Artifacts/liquid-spec-reviewed \
        --tests-log <swift test output> --reference Artifacts/reference/reference.json --results <results.json> --output <compatibility.json>
    python3 -B Scripts/compare_with_ruby.py chart --results <results.json> --compatibility <compatibility.json>

`measure` builds the Swift runner in release mode, installs the pinned Ruby gems
into an external directory, then starts each engine in its own process in
alternating order (A B C, C B A, ...) so drift on the machine affects every
engine alike. Each process times every workload in Tools/RubyComparison/Workloads.json
and writes its rendered output; the run fails unless every engine produced
byte-identical output. The result keeps every raw sample, the machine and the
exact tool versions.

`all` runs measure, then the liquid-spec-reviewed and reference lanes and the
Golden Liquid tests for the same commit, then compatibility and chart.
`compatibility` condenses the liquid-spec-reviewed lane, the Golden Liquid and
probe test output and the benchmark output comparison into one record.
`chart` turns a result file and a compatibility record into the SVG charts that
the README shows. Ruby is a development tool here, never a package dependency.
"""
import argparse
import datetime
import hashlib
import json
import os
import platform
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'Tools/RubyComparison'
RUBY_VERSION = '4.0.1'
LIQUID_VERSION = '5.14.0'
ENGINES = {
    'ruby': 'Ruby Liquid 5.14.0 (Ruby 4.0.1, interpreter)',
    'ruby-yjit': 'Ruby Liquid 5.14.0 (Ruby 4.0.1 + YJIT)',
    'swift': 'Swift-Liquid (Swift 6.4, release build)',
}
METRICS = ['parse_us', 'render_us', 'parse_render_us']


def run(command, **options):
    result = subprocess.run(command, capture_output=True, text=True, **options)
    if result.returncode:
        sys.stderr.write(result.stdout[-4000:] + result.stderr[-4000:])
        raise SystemExit(f'Command failed ({result.returncode}): ' + ' '.join(command))
    return result.stdout


def first_line(command):
    try:
        return run(command).strip().splitlines()[0]
    except (OSError, subprocess.CalledProcessError, IndexError):
        return None


def machine(label):
    info = {'label': label, 'system': platform.system(), 'arch': platform.machine(),
            'kernel': platform.release(), 'logicalCPUs': os.cpu_count()}
    if platform.system() == 'Darwin':
        info['cpu'] = first_line(['sysctl', '-n', 'machdep.cpu.brand_string'])
        memory = first_line(['sysctl', '-n', 'hw.memsize'])
        info['memoryGiB'] = round(int(memory) / 2**30, 1) if memory else None
        info['os'] = 'macOS ' + (first_line(['sw_vers', '-productVersion']) or '?')
    else:
        cpuinfo = Path('/proc/cpuinfo').read_text() if Path('/proc/cpuinfo').exists() else ''
        info['cpu'] = next((line.split(':', 1)[1].strip() for line in cpuinfo.splitlines() if line.startswith('model name')), None)
        meminfo = Path('/proc/meminfo').read_text() if Path('/proc/meminfo').exists() else ''
        total = next((line.split()[1] for line in meminfo.splitlines() if line.startswith('MemTotal:')), None)
        info['memoryGiB'] = round(int(total) / 2**20, 1) if total else None
        release = Path('/etc/os-release')
        if release.exists():
            fields = dict(line.split('=', 1) for line in release.read_text().splitlines() if '=' in line)
            info['os'] = fields.get('PRETTY_NAME', '').strip('"')
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        info['ci'] = {'provider': 'GitHub Actions', 'runner': os.environ.get('RUNNER_NAME'),
                      'image': os.environ.get('ImageOS'), 'imageVersion': os.environ.get('ImageVersion'),
                      'run': f"{os.environ.get('GITHUB_SERVER_URL')}/{os.environ.get('GITHUB_REPOSITORY')}/actions/runs/{os.environ.get('GITHUB_RUN_ID')}"}
    return info


def source_identity():
    commit = run(['git', '-C', str(ROOT), 'rev-parse', 'HEAD']).strip()
    dirty = bool(run(['git', '-C', str(ROOT), 'status', '--porcelain']).strip())
    return {'commit': commit, 'clean': not dirty}


def summarize(values):
    return {'median': round(statistics.median(values), 3), 'min': round(min(values), 3), 'max': round(max(values), 3)}


def measure(args):
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, TZ='UTC', LC_ALL='C.UTF-8')
    gems = Path(args.gem_path or tempfile.mkdtemp(prefix='liquid-ruby-gems-')).resolve()
    ruby_env = dict(env, BUNDLE_GEMFILE=str(TOOL / 'Gemfile'), BUNDLE_PATH=str(gems), BUNDLE_FROZEN='true')
    ruby_env.pop('RUBYOPT', None)
    ruby_version = run(['ruby', '-e', 'print RUBY_VERSION'], env=ruby_env)
    if ruby_version != RUBY_VERSION:
        raise SystemExit(f'Ruby {RUBY_VERSION} required, found {ruby_version}')
    run(['bundle', 'install', '--quiet'], env=ruby_env)
    liquid = run(['bundle', 'exec', 'ruby', '-e', 'require "liquid"; print Liquid::VERSION'], env=ruby_env)
    if liquid != LIQUID_VERSION:
        raise SystemExit(f'Liquid {LIQUID_VERSION} required, found {liquid}')

    if ROOT.name != 'Swift-Liquid':
        raise SystemExit('Check out the repository in a directory named Swift-Liquid (SwiftPM package identity)')
    swift_flags = ['-c', 'release', '--package-path', str(TOOL)]
    print('Building the Swift runner (release)…', file=sys.stderr)
    run(['swift', 'build'] + swift_flags, env=env)
    swift_binary = Path(run(['swift', 'build'] + swift_flags + ['--show-bin-path'], env=env).strip().splitlines()[-1]) / 'RubyComparison'

    commands = {
        'ruby': ['bundle', 'exec', 'ruby', '--disable-yjit', str(TOOL / 'bench.rb')],
        'ruby-yjit': ['bundle', 'exec', 'ruby', '--yjit', str(TOOL / 'bench.rb')],
        'swift': [str(swift_binary)],
    }
    engines = args.engines.split(',')
    unknown = set(engines) - set(commands)
    if unknown:
        raise SystemExit('Unknown engines: ' + ', '.join(sorted(unknown)))
    rounds = []
    outputs = {}
    for index in range(args.rounds):
        order = engines if index % 2 == 0 else list(reversed(engines))
        for engine in order:
            directory = Path(tempfile.mkdtemp(prefix=f'liquid-{engine}-'))
            print(f'Round {index + 1}/{args.rounds}: {engine}', file=sys.stderr)
            command = commands[engine] + [str(TOOL / 'Workloads.json'), str(TOOL / 'Fixtures'), str(directory),
                                          str(args.samples), str(args.warmup)]
            document = json.loads(run(command, env=ruby_env if engine.startswith('ruby') else env))
            rounds.append({'round': index + 1, 'engine': engine, 'runtime': document.get('runtime'),
                           'results': {name: {metric: [round(value, 3) for value in entry[metric]] for metric in METRICS}
                                       for name, entry in document['results'].items()}})
            for path in sorted(directory.iterdir()):
                digest = hashlib.sha256(path.read_bytes()).hexdigest()
                outputs.setdefault(path.stem, {}).setdefault(digest, {'bytes': path.stat().st_size, 'engines': set()})['engines'].add(engine)

    identical = {name: len(variants) == 1 for name, variants in outputs.items()}
    summary = {}
    for engine in engines:
        entries = [entry for entry in rounds if entry['engine'] == engine]
        summary[engine] = {
            name: {metric: summarize([statistics.median(entry['results'][name][metric]) for entry in entries]) for metric in METRICS}
            for name in entries[0]['results']}
    swift_version = first_line(['swift', '--version'])
    result = {
        'schemaVersion': 1,
        'generatedUTC': datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat(),
        'machine': machine(args.machine_label),
        'source': source_identity(),
        'toolchains': {'swift': swift_version, 'ruby': first_line(['ruby', '--version']), 'liquidGem': liquid,
                       'gemfileLockSHA256': hashlib.sha256((TOOL / 'Gemfile.lock').read_bytes()).hexdigest()},
        'engines': {engine: ENGINES[engine] for engine in engines},
        'method': {'rounds': args.rounds, 'samplesPerRound': args.samples, 'warmupSamples': args.warmup,
                   'order': 'alternating ' + ' '.join(engines) + ' / reversed, one process per engine and round',
                   'sample': 'mean microseconds per iteration over the workload iteration count',
                   'statistic': 'median of each round\'s sample median; min/max across rounds',
                   'timezone': 'UTC'},
        'outputs': {name: {'identical': identical[name],
                           'variants': [{'sha256': digest, 'bytes': value['bytes'], 'engines': sorted(value['engines'])}
                                        for digest, value in variants.items()]}
                    for name, variants in sorted(outputs.items())},
        'summary': summary,
        'rounds': rounds,
    }
    path = output / 'results.json'
    path.write_text(json.dumps(result, indent=1) + '\n')
    print(f'Wrote {path}', file=sys.stderr)
    for name, entry in sorted(summary.get('swift', {}).items()):
        line = f'{name:14}'
        for engine in engines:
            line += f"  {engine} render {summary[engine][name]['render_us']['median']:>10.2f} µs"
        print(line, file=sys.stderr)
    if not all(identical.values()):
        raise SystemExit('Engines rendered different output: ' + ', '.join(name for name, same in identical.items() if not same))


# ---------------------------------------------------------------------------
# Charts: plain SVG with light and dark styles, no plotting dependency.

STYLE = '''<style>
text{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;fill:#1f2328}
.muted{fill:#59636e}.grid{stroke:#d1d9e0}.axis{stroke:#59636e}
.swift{fill:#f05138}.parse{fill:#fbc4b8}.both{fill:#a8321f}.ruby{fill:#8c959f}
.match{fill:#1a7f37}.conflict{fill:#bf8700}.skip{fill:#d1d9e0}.bg{fill:#ffffff}
@media (prefers-color-scheme: dark){text{fill:#f0f6fc}.muted{fill:#9198a1}.grid{stroke:#3d444d}.axis{stroke:#9198a1}
.ruby{fill:#656c76}.both{fill:#ff8a73}.parse{fill:#7a2a1c}.skip{fill:#3d444d}.match{fill:#3fb950}.conflict{fill:#d29922}.bg{fill:#0d1117}}
</style>'''


def escape(text):
    return str(text).replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def factor_label(value):
    return f'{value:.1f}×' if value < 10 else f'{value:.0f}×'


def performance_svg(results, baseline):
    import math
    summary = results['summary']
    names = list(summary['swift'])
    rows = []
    for name in names:
        reference = summary[baseline][name]
        swift = summary['swift'][name]
        rows.append((name, *(reference[metric]['median'] / swift[metric]['median'] for metric in METRICS)))
    low = min(0.5, min(min(r[1:]) for r in rows) / 1.3)
    high = max(8.0, max(max(r[1:]) for r in rows) * 1.3)
    left, width, top, row_height = 130, 470, 74, 54
    height = top + row_height * len(rows) + 84

    def x(value):
        return left + (math.log(value) - math.log(low)) / (math.log(high) - math.log(low)) * width

    machine_info = results['machine']
    caption = f"{machine_info.get('cpu') or machine_info['arch']} · {machine_info.get('os', machine_info['system'])} · {results['generatedUTC'][:10]}"
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="640" height="{height}" viewBox="0 0 640 {height}" role="img" '
             f'aria-label="Swift-Liquid speed relative to {escape(results["engines"][baseline])}">', STYLE,
             f'<rect class="bg" width="640" height="{height}" rx="6"/>',
             f'<text x="20" y="28" font-size="16" font-weight="600">Speed relative to {escape(results["engines"][baseline])}</text>',
             f'<text x="20" y="48" font-size="12" class="muted">Higher is faster. Same machine, same templates and data, byte-identical output. Log scale.</text>']
    ticks = [t for t in [0.25, 0.5, 1, 2, 4, 8, 16, 32, 64] if low <= t <= high]
    for tick in ticks:
        parts.append(f'<line class="{"axis" if tick == 1 else "grid"}" x1="{x(tick):.1f}" x2="{x(tick):.1f}" y1="{top - 8}" y2="{top + row_height * len(rows)}"/>')
        parts.append(f'<text x="{x(tick):.1f}" y="{top + row_height * len(rows) + 16}" font-size="11" text-anchor="middle" class="muted">{tick:g}×</text>')
    for index, (name, parse, render, both) in enumerate(rows):
        y = top + index * row_height
        parts.append(f'<text x="{left - 10}" y="{y + 27}" font-size="13" text-anchor="end">{escape(name)}</text>')
        for offset, value, css in [(4, parse, 'parse'), (19, render, 'swift'), (34, both, 'both')]:
            start, end = x(1), x(value)
            parts.append(f'<rect class="{css}" x="{min(start, end):.1f}" y="{y + offset}" width="{max(abs(end - start), 1):.1f}" height="13" rx="2"/>')
            anchor, dx = ('start', 5) if value >= 1 else ('end', -5)
            parts.append(f'<text x="{end + dx:.1f}" y="{y + offset + 11}" font-size="11" text-anchor="{anchor}">{factor_label(value)}</text>')
    legend_y = top + row_height * len(rows) + 38
    for offset, css, label in [(0, 'parse', 'parse'), (80, 'swift', 'render a parsed template'), (280, 'both', 'parse + render')]:
        parts.append(f'<rect class="{css}" x="{left + offset}" y="{legend_y - 10}" width="12" height="12" rx="2"/><text x="{left + offset + 18}" y="{legend_y}" font-size="12">{label}</text>')
    parts.append(f'<text x="20" y="{legend_y + 26}" font-size="11" class="muted">{escape(caption)}</text>')
    parts.append('</svg>')
    return '\n'.join(parts) + '\n'


def compatibility_svg(record):
    suites = record['suites']
    left, width, top, row_height = 20, 600, 70, 62
    height = top + row_height * len(suites) + 40
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="640" height="{height}" viewBox="0 0 640 {height}" role="img" '
             'aria-label="Swift-Liquid compatibility with Ruby Liquid">', STYLE,
             f'<rect class="bg" width="640" height="{height}" rx="6"/>',
             '<text x="20" y="28" font-size="16" font-weight="600">Compatibility with Shopify Liquid 5.14.0</text>',
             f'<text x="20" y="48" font-size="12" class="muted">{escape(record["caption"])}</text>']
    for index, suite in enumerate(suites):
        y = top + index * row_height
        total = suite['total']
        parts.append(f'<text x="{left}" y="{y + 12}" font-size="13" font-weight="600">{escape(suite["name"])}</text>')
        parts.append(f'<text x="{left + width}" y="{y + 12}" font-size="12" text-anchor="end">{suite["matched"]:,} of {total:,} match</text>')
        cursor = left
        conflicts = suite.get('referenceConflicts', 0)
        skipped = suite.get('notExecuted', 0)
        spans = {'conflict': max(width * conflicts / total, 3) if conflicts else 0,
                 'skip': max(width * skipped / total, 3) if skipped else 0}
        spans['match'] = width - spans['conflict'] - spans['skip']
        for css in ['match', 'conflict', 'skip']:
            if spans[css]:
                parts.append(f'<rect class="{css}" x="{cursor:.1f}" y="{y + 20}" width="{spans[css]:.1f}" height="16"/>')
                cursor += spans[css]
        parts.append(f'<text x="{left}" y="{y + 52}" font-size="11" class="muted">{escape(suite["note"])}</text>')
    legend_y = top + row_height * len(suites) + 16
    for offset, css, label in [(0, 'match', 'identical result'), (140, 'conflict', 'Ruby reference fails the expectation too'), (420, 'skip', 'not executed (out of scope)')]:
        parts.append(f'<rect class="{css}" x="{left + offset}" y="{legend_y - 10}" width="12" height="12" rx="2"/><text x="{left + offset + 18}" y="{legend_y}" font-size="12">{label}</text>')
    parts.append('</svg>')
    return '\n'.join(parts) + '\n'


def tested_cases(log, title):
    import re
    match = re.search(r'\u2714 Test "' + re.escape(title) + r'" with ([0-9]+) test cases passed', log)
    if not match:
        raise SystemExit(f'No passing "{title}" result in the test log')
    return int(match.group(1))


def compatibility(args):
    review = json.loads((args.spec_review / 'review/REVIEWED_RESULT.json').read_text())
    if review.get('status') != 'passed-with-reviewed-reference-conflicts' or review.get('unexpectedFailures') != 0:
        raise SystemExit('The reviewed liquid-spec result is not admissible: ' + str(review.get('status')))
    log = args.tests_log.read_text(errors='replace')
    golden = tested_cases(log, 'Golden Liquid')
    probes = tested_cases(log, 'Native compatibility probes')
    reference = json.loads(args.reference.read_text())
    if reference.get('failed') != 0 or reference.get('referenceErrors') != 0 or reference.get('passed') != reference.get('observed'):
        raise SystemExit('The Ruby reference lane did not confirm every expectation')
    # The reference lane replays the same pinned expectations on Ruby Liquid itself.
    reference_golden, reference_probes = reference['goldenCases'], reference['compatibilityProbes']
    results = json.loads(args.results.read_text())
    outputs = results['outputs']
    same = sum(1 for entry in outputs.values() if entry['identical'])
    matched, conflicts, skipped = review['matched'], review['reviewedConflicts'], review['notExecuted']
    record = {
        'schemaVersion': 1,
        'generatedUTC': datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat(),
        'source': review['sourceRevision'],
        'pins': review['pins'],
        'caption': f"Swift-Liquid {review['sourceRevision']['commit'][:7]} against Shopify/liquid 5.14.0 ({review['pins']['ruby'][:7]}) on Ruby 4.0.1",
        'suites': [
            {'name': f"Shopify liquid-spec 2.0.0 ({matched + conflicts + skipped:,} variants)", 'total': matched + conflicts + skipped,
             'matched': matched, 'referenceConflicts': conflicts, 'notExecuted': skipped,
             'note': f"0 unexpected failures; {conflicts} expectations also fail on Ruby; {skipped} need Ruby objects or unsupported modes"},
            {'name': f'Golden Liquid ({golden:,} cases)', 'total': golden, 'matched': golden,
             'note': f"Independent suite by James Prior; every case, no exclusions; Ruby passes {reference_golden:,} of {golden:,}"},
            {'name': f'Ruby compatibility probes ({probes} cases)', 'total': probes, 'matched': probes,
             'note': f"Scalars, equality, arithmetic, modes, dates, recovery; Ruby passes {reference_probes} of {probes}"},
            {'name': f'Benchmark workloads ({len(outputs)} templates)', 'total': len(outputs), 'matched': same,
             'note': 'Rendered output of the performance comparison, compared byte for byte with Ruby'},
        ],
        'evidence': {'referenceSHA256': hashlib.sha256(args.reference.read_bytes()).hexdigest(),
                     'referenceObserved': reference['observed'], 'referencePassed': reference['passed'],
                     'reviewedResultSHA256': hashlib.sha256((args.spec_review / 'review/REVIEWED_RESULT.json').read_bytes()).hexdigest(),
                     'rawReceiptSHA256': review['rawReceiptSHA256'], 'excludedByCategory': review['excludedByCategory'],
                     'issue': review['issue']},
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(record, indent=1) + '\n')
    print(f'Wrote {args.output}', file=sys.stderr)


def chart(args):
    results = json.loads(args.results.read_text())
    record = json.loads(args.compatibility.read_text())
    args.output_dir.mkdir(parents=True, exist_ok=True)
    (args.output_dir / 'ruby-comparison-performance.svg').write_text(performance_svg(results, args.baseline))
    (args.output_dir / 'ruby-comparison-compatibility.svg').write_text(compatibility_svg(record))
    print(f'Wrote charts to {args.output_dir}', file=sys.stderr)


def everything(args):
    output = args.output.resolve()
    measure(args)
    for lane, extra in [('liquid-spec-reviewed', ['--spec-path', str(args.spec_path)]), ('reference', [])]:
        print(f'Running the {lane} lane…', file=sys.stderr)
        run([sys.executable, '-B', str(ROOT / 'Scripts/ci.py'), '--lane', lane,
             '--reference-path', str(args.reference_path)] + extra, cwd=ROOT)
    print('Running Golden Liquid and the compatibility probes…', file=sys.stderr)
    (output / 'golden-tests.log').write_text(run(['swift', 'test', '--package-path', str(ROOT), '--filter', 'GoldenTests'],
                                                 env=dict(os.environ, TZ='UTC')))
    compatibility(argparse.Namespace(spec_review=ROOT / 'Artifacts/liquid-spec-reviewed', tests_log=output / 'golden-tests.log',
                                     reference=ROOT / 'Artifacts/reference/reference.json', results=output / 'results.json',
                                     output=output / 'compatibility.json'))
    chart(argparse.Namespace(results=output / 'results.json', compatibility=output / 'compatibility.json',
                             baseline='ruby-yjit', output_dir=output / 'charts'))


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest='command', required=True)
    m = commands.add_parser('measure', help='Measure both engines on this machine')
    a = commands.add_parser('all', help='Measure, qualify compatibility and draw charts for this commit')
    a.add_argument('--spec-path', type=Path, required=True, help='Clean checkout of the pinned liquid-spec')
    a.add_argument('--reference-path', type=Path, required=True, help='Clean checkout of the pinned Shopify/liquid')
    for parser_ in (m, a):
        parser_.add_argument('--output', type=Path, default=ROOT / 'Artifacts/ruby-comparison')
        parser_.add_argument('--rounds', type=int, default=6)
        parser_.add_argument('--samples', type=int, default=15)
        parser_.add_argument('--warmup', type=int, default=3)
        parser_.add_argument('--engines', default='ruby,ruby-yjit,swift')
        parser_.add_argument('--machine-label', default=f'{platform.system()} {platform.machine()}')
        parser_.add_argument('--gem-path', help='External directory for the pinned gems (default: a new temporary directory)')
    c = commands.add_parser('chart', help='Render README charts from recorded results')
    c.add_argument('--results', type=Path, required=True)
    c.add_argument('--compatibility', type=Path, default=TOOL / 'Results/compatibility.json')
    c.add_argument('--baseline', default='ruby-yjit')
    c.add_argument('--output-dir', type=Path, default=ROOT / 'Documentation/Images')
    k = commands.add_parser('compatibility', help='Condense conformance evidence for the README chart')
    k.add_argument('--spec-review', type=Path, required=True, help='Artifacts directory of the liquid-spec-reviewed lane')
    k.add_argument('--tests-log', type=Path, required=True, help="Output of swift test --filter GoldenTests")
    k.add_argument('--reference', type=Path, required=True, help='reference.json of the reference lane')
    k.add_argument('--results', type=Path, required=True)
    k.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    {'measure': measure, 'all': everything, 'compatibility': compatibility, 'chart': chart}[args.command](args)


if __name__ == '__main__':
    main()
