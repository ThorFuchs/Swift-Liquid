#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run public qualification lanes and retain actual source/environment receipts."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import subprocess
import sys
from test_evidence import qualify
from archive_provenance import revision as archive_revision

ROOT = Path(__file__).resolve().parents[1]

def environment():
    env = os.environ.copy()
    if sys.platform == 'darwin' and not env.get('DEVELOPER_DIR'):
        selected = subprocess.run(['xcode-select', '-p'], capture_output=True, text=True).stdout.strip()
        if selected.endswith('CommandLineTools'):
            for candidate in ['/Applications/Xcode_27.2.app', '/Applications/Xcode-beta.app']:
                if Path(candidate).exists():
                    env['DEVELOPER_DIR'] = candidate + '/Contents/Developer'
                    break
    cache = ROOT / '.build/module-cache'
    cache.mkdir(parents=True, exist_ok=True)
    env['CLANG_MODULE_CACHE_PATH'] = str(cache)
    env['SWIFTPM_MODULECACHE_OVERRIDE'] = str(cache)
    env['TZ'] = 'UTC'
    return env

# Internal harnesses deliberately exercise the deprecated 4.0 render overloads until 5.0
# removes them (#90); their warnings-as-errors builds, and the test builds of the jekyll lane, keep those warnings as warnings.
KEEP_DEPRECATIONS_WARNINGS = ['-Xswiftc', '-Wwarning', '-Xswiftc', 'DeprecatedDeclaration']


def swift():
    return ['xcrun', 'swift'] if sys.platform == 'darwin' else ['swift']

def source_snapshot():
    paths = [ROOT / name for name in ['Package.swift', 'Package.resolved', 'README.md', 'CHANGELOG.md', 'LICENSE', 'NOTICE',
        'THIRD_PARTY_NOTICES.md', 'CONTRIBUTING.md', 'CODE_OF_CONDUCT.md', 'SECURITY.md', 'SUPPORT.md', 'RELEASING.md', 'AGENTS.md', '.editorconfig', '.gitignore', '.spi.yml']]
    for folder in ['Sources', 'Tests', 'Scripts', 'Documentation', 'Examples', 'Tools', 'Licenses', '.github']:
        paths += [p for p in (ROOT / folder).rglob('*') if p.is_file() and '.build' not in p.parts and '__pycache__' not in p.parts]
    return [{'path': str(p.relative_to(ROOT)), 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(paths)]

def source_revision(archive_provenance=None):
    if archive_provenance is not None:
        return archive_revision(ROOT, archive_provenance, source_snapshot())
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=ROOT, text=True).strip()
    return {'commit': git('rev-parse', 'HEAD'), 'tree': git('rev-parse', 'HEAD^{tree}'),
            'clean': not bool(git('status', '--porcelain'))}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--lane', choices=['native', 'safety', 'docs', 'release-docs', 'performance', 'reference', 'jekyll-reference', 'development', 'platforms', 'archive', 'matched-performance', 'installation', 'swift-json-2', 'api', 'jekyll', 'macros', 'wasi', 'liquid-spec', 'liquid-spec-reviewed', 'conformance-console', 'fixture-inventory', 'quoted-literal-reviewed', 'quoted-literal-raw', 'method-drop', 'index-drop', 'boolean-drop', 'number-drop', 'string-drop', 'sequence-drop', 'nested-drop', 'nil-drop', 'opaque-drop', 'error-drop', 'error-drop-inline'], default='native')
    parser.add_argument('--output-root', type=Path,
                        help='External artifacts root for isolated liquid-spec or conformance-console runs')
    parser.add_argument('--bundle-path', type=Path, help='Bundler install directory outside the repository (jekyll-reference lane)')
    parser.add_argument('--reference-path', type=Path, help='Clean checkout of the pinned Shopify reference (reference or liquid-spec lane)')
    parser.add_argument('--spec-path', type=Path, help='Clean pinned liquid-spec checkout for the opt-in functional lane')
    parser.add_argument('--historical-matrix', type=Path, help='Retained earlier eligibility matrix for fixture-inventory reconciliation')
    parser.add_argument('--current-receipt', type=Path, help='Optional clean independent receipt for fresh fixture-materialization comparison')
    parser.add_argument('--archive-provenance', type=Path,
                        help='Inspected producer archive provenance for a Git-free native export')
    args = parser.parse_args()
    if args.archive_provenance is not None and args.lane != 'native':
        parser.error('--archive-provenance is only for native qualification of a source export')
    if args.output_root is not None:
        if args.lane not in ['liquid-spec', 'liquid-spec-reviewed', 'conformance-console', 'fixture-inventory', 'quoted-literal-reviewed', 'quoted-literal-raw', 'method-drop', 'index-drop', 'boolean-drop', 'number-drop', 'string-drop', 'sequence-drop', 'nested-drop', 'nil-drop', 'opaque-drop', 'error-drop', 'error-drop-inline']:
            parser.error('--output-root is supported only for isolated conformance lanes')
        if args.output_root.resolve().is_relative_to(ROOT):
            parser.error('--output-root must be outside the source checkout')
    output = (args.output_root.resolve() if args.output_root else ROOT / 'Artifacts') / args.lane
    output.mkdir(parents=True, exist_ok=True)
    env = environment()
    env['LIQUID_TEST_EVIDENCE_PROBE_OUTPUT'] = str(output / 'runner-probe')
    receipt = {'lane': args.lane, 'startedUTC': datetime.datetime.now(datetime.timezone.utc).isoformat(),
               'platform': platform.platform(), 'sourceRevision': source_revision(args.archive_provenance), 'sources': source_snapshot(), 'commands': [], 'status': 'failed'}

    def run(command, name, check=True):
        if command[:len(swift())] == swift() and "--version" not in command:
            flags = shlex.split(env.get("LIQUID_SWIFTPM_FLAGS", ""))
            position = len(swift()) + 1 if command[len(swift())] == "package" else len(command)
            command = command[:position] + flags + command[position:]
        result = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)
        (output / (name + '.log')).write_text(result.stdout + result.stderr)
        receipt['commands'].append({'command': command, 'exitCode': result.returncode, 'log': name + '.log'})
        if check and result.returncode:
            raise RuntimeError(f'{name} failed; see {output / (name + ".log")}')
        return result.stdout if check else result

    def run_tests(options, name, profile='full'):
        events = output / (name + '.events.jsonl')
        summary = output / (name + '.tests.json')
        events.unlink(missing_ok=True)
        summary.unlink(missing_ok=True)
        result = run(swift() + ['test', *options, '--event-stream-version', '0',
                              '--event-stream-output-path', str(events)], name, check=False)
        evidence = qualify(events, ROOT / 'Tests/TestInventory.json', profile, result.returncode)
        evidence.update(name=name, events=events.name, summary=summary.name)
        summary.write_text(json.dumps(evidence, indent=2) + '\n')
        receipt.setdefault('testLanes', []).append(evidence)
        if evidence['status'] != 'passed':
            raise RuntimeError(f'{name} failed structured admission; see {summary}')

    try:
        if env.get('GITHUB_ACTIONS') == 'true':
            receipt['runner'] = {key: env.get(key) for key in ['LIQUID_RUNNER_ENVIRONMENT', 'RUNNER_OS', 'RUNNER_ARCH', 'ImageOS', 'ImageVersion', 'GITHUB_SHA']}
            if env.get('LIQUID_RUNNER_ENVIRONMENT') != 'github-hosted':
                raise RuntimeError('CI qualification requires a GitHub-hosted runner')
        if args.lane in ['reference', 'jekyll-reference']:
            # The pinned Shopify and Jekyll references are Ruby only; they run without a Swift toolchain.
            receipt['toolchain'] = None
        else:
            version = run(swift() + ['--version'], 'toolchain')
            receipt['toolchain'] = version.strip()
            match = re.search(r'Swift version (\d+)\.(\d+)', version)
            if not match or tuple(map(int, match.groups())) < (6, 4):
                raise RuntimeError('Swift 6.4 or later is required')
        run([sys.executable, '-B', 'Scripts/public_check.py'], 'public-check')
        if args.lane in ['native', 'development', 'safety']:
            run([sys.executable, '-B', 'Scripts/generate_sync_renderer.py', '--check'], 'synchronous-render-path')
            run([sys.executable, '-B', 'Scripts/check_quoted_literal_review.py'], 'quoted-review-policy')
            run([sys.executable, '-B', 'Scripts/check_quoted_literal_review_contract.py'], 'quoted-review-negative-controls')
        if args.lane in ['native', 'development']:
            run([sys.executable, '-B', 'Scripts/check_liquid_spec_review.py'], 'reviewed-conflict-contract')
            run([sys.executable, '-B', 'Scripts/check_archive_provenance.py'], 'archive-provenance-contract')
            run([sys.executable, '-B', 'Scripts/check_workflow_policy.py'], 'workflow-policy-regressions')
            run([sys.executable, '-B', 'Scripts/check_release_evidence.py'], 'release-evidence-contract')
            run([sys.executable, '-B', 'Scripts/check_test_evidence.py'], 'test-evidence-contract')
            run(swift() + ['build', '-Xswiftc', '-warnings-as-errors'], 'debug-build')
            run_tests([], 'debug-tests')
            if args.lane == 'native':
                run(swift() + ['build', '-c', 'release', '-Xswiftc', '-warnings-as-errors'], 'release-build')
                run_tests(['-c', 'release'], 'release-tests')
                for repeat in [1, 2]:
                    run_tests(['--filter', 'AdversarialTests|cancellation|suspension'],
                              f'adversarial-repeat-{repeat}', profile='adversarial')
            run(swift() + ['run', '--package-path', 'Examples/Consumer', 'LiquidConsumer'], 'consumer')
            run(swift() + ['run', '--package-path', 'Examples/FiltersConsumer', 'LiquidFiltersConsumer'], 'filters-consumer')
            run(swift() + ['run', '--package-path', 'Examples/InspectionConsumer', 'LiquidInspectionConsumer'], 'inspection-consumer')
            run(swift() + ['run', '--package-path', 'Examples/MetricsConsumer', 'LiquidMetricsConsumer'], 'metrics-consumer')
            run(swift() + ['run', '--package-path', 'Examples/DependencyConsumer', 'LiquidDependencyConsumer'], 'dependency-consumer')
            run(swift() + ['run', '--package-path', 'Examples/RegistryConsumer', 'LiquidRegistryConsumer'], 'registry-consumer')
            run(swift() + ['run', '--package-path', 'Examples/ExactRegistryConsumer', 'LiquidExactRegistryConsumer'], 'exact-registry-consumer')
            run(swift() + ['run', '--package-path', 'Examples/ReportConsumer', 'LiquidReportConsumer'], 'report-consumer')
            run([sys.executable, '-B', 'Scripts/check_readme_examples.py'], 'readme-consumer')
            binary_path = run(swift() + ['build', '--show-bin-path'], 'binary-path').strip().splitlines()[-1]
            run([sys.executable, '-B', 'Scripts/check_cli.py', str(Path(binary_path) / 'liquid')], 'cli')
            run([sys.executable, '-B', 'Scripts/check_api_i02_cli.py', str(Path(binary_path) / 'liquid')], 'cli-api-i02')
            run([sys.executable, '-B', 'Scripts/check_api_i02_extended.py', str(Path(binary_path) / 'liquid')], 'cli-api-i02-extended')
            run([sys.executable, '-B', 'Scripts/check_cli_documentation.py', str(Path(binary_path) / 'liquid')], 'cli-documentation-examples')
            run([sys.executable, '-B', 'Scripts/check_dependencies.py', str(Path(binary_path) / 'liquid')], 'dependency-cli-schema')
        elif args.lane == 'installation':
            run([sys.executable, '-B', 'Scripts/check_installation.py'], 'published-installation')
        elif args.lane == 'swift-json-2':
            run([sys.executable, '-B', 'Scripts/check_swift_json_major.py'], 'swift-json-2')
        elif args.lane == 'api':
            # Keeps a minor release additive: the public API is compared with the
            # baseline release in Documentation/APICompatibility.json.
            run([sys.executable, '-B', 'Scripts/check_api_breakage.py'], 'api')
        elif args.lane == 'jekyll':
            # ADR-0002: LiquidJekyll and its Swift-GFM and Swift-Highlight graph build only with
            # the Jekyll trait; its tests compare against the Jekyll reference fixtures.
            run(swift() + ['build', '--traits', 'Jekyll', '--build-tests', '-Xswiftc', '-warnings-as-errors', *KEEP_DEPRECATIONS_WARNINGS], 'jekyll-build')
            run_tests(['--traits', 'Jekyll', '--skip-build', '--filter', 'LiquidJekyllTests'], 'jekyll-tests', profile='jekyll')
        elif args.lane == 'macros':
            # ADR-0004 amendment (#112): the extension macros and swift-syntax build only with the
            # Macros trait; the tests cover expansions, compile-time errors and rendering.
            run(swift() + ['build', '--traits', 'Macros', '--build-tests', '-Xswiftc', '-warnings-as-errors', *KEEP_DEPRECATIONS_WARNINGS], 'macros-build')
            run_tests(['--traits', 'Macros', '--skip-build', '--filter', 'LiquidMacroTests'], 'macros-tests', profile='macros')
        elif args.lane == 'safety':
            # The inventory is Swift Testing. On Linux the empty XCTest runner
            # independently reports leaks even with zero tests. Keep all
            # inventory admission and sanitizer exit checks; select the runner.
            testing = ['--disable-xctest', '--enable-swift-testing'] if sys.platform.startswith('linux') else []
            if sys.platform.startswith('linux'):
                # Parity with the Apple-host gate this lane replaced: Darwin ASan has no
                # LeakSanitizer. On Linux LSan reports process-lifetime fixture caches
                # (indirect LiquidValue boxes kept until exit) as direct leaks.
                env['ASAN_OPTIONS'] = ':'.join(filter(None, [env.get('ASAN_OPTIONS'), 'detect_leaks=0']))
            run_tests(testing + ['--sanitize', 'address', '--scratch-path', '.build/address'], 'address')
            run_tests(testing + ['--sanitize', 'thread', '--scratch-path', '.build/thread', '--filter', 'concurrentRenders|SuccessfulFixtureCacheTests'], 'thread', profile='thread')
        elif args.lane == 'quoted-literal-reviewed':
            run([sys.executable, '-B', 'Scripts/check_quoted_literal_review.py'], 'review-policy')
            run([sys.executable, '-B', 'Scripts/check_quoted_literal_review_contract.py'], 'review-policy-negative-controls')
            run_tests(['--filter', 'QuotedLiteralReviewedTests|SourceOwnershipSecurityTests|QuotedMarkupSecurityTests|QuotedStringCompatibilityTests'],
                      'reviewed-tests', profile='quotedReviewed')
        elif args.lane == 'quoted-literal-raw':
            run([sys.executable, '-B', 'Scripts/check_quoted_literal_review.py'], 'review-policy')
            events = output / 'raw-tests.events.jsonl'
            raw = run(swift() + ['test', '--package-path', 'Tools/QuotedStringRawTests', '--filter',
                                 'referenceBytesAndParsePhase|recoveryPhaseAndBytes', '--event-stream-version', '0',
                                 '--event-stream-output-path', str(events)], 'raw-tests', check=False)
            receipt['rawVerdict'] = {'exitCode': raw.returncode, 'status': 'failed' if raw.returncode else 'passed'}
            if raw.returncode != 1:
                raise RuntimeError('Raw quoted-literal verdict changed; reassess all observations')
            run([sys.executable, '-B', 'Scripts/check_quoted_raw_observations.py', '--log', str(output / 'raw-tests.log'),
                 '--events', str(events), '--output', str(output / 'raw-observation-audit.json')], 'raw-observation-audit')
            run([sys.executable, '-B', 'Scripts/check_quoted_raw_contract.py', '--log', str(output / 'raw-tests.log'),
                 '--events', str(events)], 'raw-audit-negative-controls')
        elif args.lane == 'conformance-console':
            run([sys.executable, '-B', 'Scripts/check_workflow_policy.py'], 'workflow-policy-regressions')
            run([sys.executable, '-B', 'Scripts/check_archive_provenance.py'], 'archive-provenance-contract')
            run([sys.executable, '-B', 'Scripts/check_conformance_console.py'], 'console-contract')
            run(['ruby', 'Tools/LiquidSpecAdapter/check_safe_fixture_preparation.rb'], 'safe-fixture-preparation')
            run([sys.executable, '-B', 'Scripts/check_sl21_inventory.py'], 'fixture-inventory-identity')
        elif args.lane == 'fixture-inventory':
            if not args.spec_path or not args.historical_matrix:
                raise RuntimeError('fixture-inventory requires --spec-path and --historical-matrix')
            run(['ruby', 'Tools/LiquidSpecAdapter/check_safe_fixture_preparation.rb'], 'safe-fixture-preparation')
            run([sys.executable, '-B', 'Scripts/check_sl21_inventory.py'], 'identity-negative-controls')
            run([sys.executable, '-B', 'Scripts/check_sl21_generator_evidence.py', '--matrix', str(args.historical_matrix),
                 '--receipt', str(args.historical_matrix.parent.parent / 'receipt.json')], 'generator-evidence')
            run(['ruby', 'Tools/LiquidSpecAdapter/inventory_fixtures.rb', str(args.spec_path), str(output / 'inventory.json')], 'inventory')
            run([sys.executable, '-B', 'Scripts/compare_sl21_inventory.py', '--inventory', str(output / 'inventory.json'),
                 '--earlier-matrix', str(args.historical_matrix), '--output', str(output / 'comparison.json')], 'identity-comparison')
            materialization_command = [sys.executable, '-B', 'Scripts/compare_sl21_materialization.py', '--inventory', str(output / 'inventory.json'),
                 '--historical-matrix', str(args.historical_matrix), '--historical-traces', str(args.historical_matrix.parent / 'RPC_TRACES.jsonl'),
                 '--historical-receipt', str(args.historical_matrix.parent.parent / 'receipt.json'),
                 '--output', str(output / 'materialization.json')]
            if args.current_receipt:
                materialization_command += ['--current-receipt', str(args.current_receipt)]
            run(materialization_command, 'materialization-comparison')
            if args.current_receipt:
                run([sys.executable, '-B', 'Scripts/reconcile_sl21_outcomes.py', '--earlier-receipt', str(args.historical_matrix.parent.parent / 'receipt.json'),
                     '--current-receipt', str(args.current_receipt), '--output', str(output / 'outcome-comparison.json')], 'outcome-comparison')
                receipt['outcomeComparisonSHA256'] = hashlib.sha256((output / 'outcome-comparison.json').read_bytes()).hexdigest()
            receipt['inventorySHA256'] = hashlib.sha256((output / 'inventory.json').read_bytes()).hexdigest()
            receipt['comparisonSHA256'] = hashlib.sha256((output / 'comparison.json').read_bytes()).hexdigest()
            receipt['materializationSHA256'] = hashlib.sha256((output / 'materialization.json').read_bytes()).hexdigest()
        elif args.lane in ['method-drop', 'index-drop', 'boolean-drop', 'number-drop', 'string-drop', 'sequence-drop', 'nested-drop', 'nil-drop', 'opaque-drop', 'error-drop', 'error-drop-inline']:
            if not args.spec_path or not args.reference_path:
                raise RuntimeError(f'{args.lane} requires --spec-path and --reference-path')
            policy_name = {'method-drop': 'MethodDropCases.json', 'index-drop': 'IndexDropCases.json', 'boolean-drop': 'BooleanDropCases.json', 'number-drop': 'NumberDropCases.json', 'string-drop': 'StringDropCases.json', 'sequence-drop': 'SequenceDropCases.json', 'nested-drop': 'NestedDropCases.json', 'nil-drop': 'NilDropCases.json', 'opaque-drop': 'OpaqueDropCases.json', 'error-drop': 'ErrorDropCases.json', 'error-drop-inline': 'ErrorDropInlineCases.json'}[args.lane]
            policy = json.loads((ROOT / 'Tools/LiquidSpecAdapter' / policy_name).read_text())
            for label, path, pin in [('spec', args.spec_path, policy['specPin']),
                                     ('reference', args.reference_path, policy['referencePin'])]:
                if run(['git', '-C', str(path), 'rev-parse', 'HEAD'], label + '-pin').strip() != pin:
                    raise RuntimeError('Wrong pinned ' + label)
                if run(['git', '-C', str(path), 'status', '--porcelain'], label + '-clean').strip():
                    raise RuntimeError('Dirty pinned ' + label)
            run(swift() + ['build', '-c', 'release', '--package-path', 'Tools/LiquidSpecAdapter', '-Xswiftc', '-warnings-as-errors', *KEEP_DEPRECATIONS_WARNINGS], 'adapter-build')
            binary_dir = run(swift() + ['build', '-c', 'release', '--package-path', 'Tools/LiquidSpecAdapter', '--show-bin-path'], 'adapter-location').strip().splitlines()[-1]
            binary = str(Path(binary_dir) / 'LiquidSpecJSONRPC')
            receipt['binarySHA256'] = hashlib.sha256(Path(binary).read_bytes()).hexdigest()
            if args.lane == 'method-drop':
                run(['ruby', 'Tools/LiquidSpecAdapter/check_method_drop_materializer.rb'], 'materializer')
            run([sys.executable, '-B', 'Scripts/check_liquid_spec_protocol.py', binary], 'protocol')
            run(['ruby', '-I', str(args.spec_path.resolve() / 'lib'), 'Tools/LiquidSpecAdapter/check_bridge.rb'], 'bridge')
            case_script = {'method-drop': 'check_method_drop.rb', 'index-drop': 'check_index_drop.rb', 'boolean-drop': 'check_boolean_drop.rb', 'number-drop': 'check_number_drop.rb', 'string-drop': 'check_string_drop.rb', 'sequence-drop': 'check_sequence_drop.rb', 'nested-drop': 'check_nested_drop.rb', 'nil-drop': 'check_nil_drop.rb', 'opaque-drop': 'check_opaque_drop.rb', 'error-drop': 'check_error_drop.rb', 'error-drop-inline': 'check_error_drop_inline.rb'}[args.lane]
            run(['ruby', '-I', str(args.reference_path.resolve() / 'lib'), '-I', str(args.spec_path.resolve() / 'lib'),
                 str(ROOT / 'Tools/LiquidSpecAdapter' / case_script), binary, str(args.spec_path.resolve()), str(output / 'cases.json')], 'cases')
            receipt['pins'] = {'spec': policy['specPin'], 'ruby': policy['referencePin']}
            receipt['caseReportSHA256'] = hashlib.sha256((output / 'cases.json').read_bytes()).hexdigest()
            receipt['traceSHA256'] = hashlib.sha256((output / 'cases.json.trace.jsonl').read_bytes()).hexdigest()
        elif args.lane == 'liquid-spec':
            if not args.spec_path or not args.reference_path:
                raise RuntimeError('liquid-spec requires --spec-path and --reference-path')
            run([sys.executable, '-B', 'Scripts/check_liquid_spec.py', '--spec-path', str(args.spec_path),
                 '--reference-path', str(args.reference_path), '--output', str(output / 'independent')], 'liquid-spec')
        elif args.lane == 'liquid-spec-reviewed':
            if not args.spec_path or not args.reference_path:
                raise RuntimeError('liquid-spec-reviewed requires --spec-path and --reference-path')
            run([sys.executable, '-B', 'Scripts/check_liquid_spec_review.py'], 'reviewed-conflict-contract')
            raw = run([sys.executable, '-B', 'Scripts/check_liquid_spec.py', '--spec-path', str(args.spec_path),
                       '--reference-path', str(args.reference_path), '--output', str(output / 'independent')], 'liquid-spec', check=False)
            if raw.returncode != 1:
                raise RuntimeError('Unexpected raw suite exit; reviewed conflicts require reassessment')
            run([sys.executable, '-B', 'Scripts/review_liquid_spec.py', '--input', str(output / 'independent'),
                 '--spec-path', str(args.spec_path), '--reference-path', str(args.reference_path),
                 '--output', str(output / 'review')], 'reviewed-result')
        elif args.lane == 'reference':
            if not args.reference_path:
                raise RuntimeError('The reference lane requires --reference-path to a clean pinned checkout')
            run(['ruby', '-I', str(args.reference_path.resolve() / 'lib'), 'Scripts/check_reference.rb', str(output / 'reference.json')], 'reference')
        elif args.lane == 'jekyll-reference':
            if not args.bundle_path:
                raise RuntimeError('The jekyll-reference lane requires --bundle-path outside the repository')
            run([sys.executable, '-B', 'Scripts/check_jekyll_reference.py', '--bundle-path', str(args.bundle_path),
                 '--output', str(output / 'jekyll-reference')], 'jekyll-reference')
        elif args.lane == 'docs':
            run([sys.executable, '-B', 'Scripts/build_documentation.py'], 'documentation')
        elif args.lane == 'release-docs':
            # The newest stable release's documentation, with this checkout's site tooling, as a preview.
            run([sys.executable, '-B', 'Scripts/build_release_documentation.py', '--fetch-tags', '--out', str(output)],
                'release-documentation')
        elif args.lane == 'platforms':
            # The complete Apple-host build. Platform-independent tests run in the Linux lanes;
            # the CLI check covers the Darwin file and stream paths.
            run(swift() + ['build', '-Xswiftc', '-warnings-as-errors'], 'host-debug-build')
            run(swift() + ['build', '--build-tests'], 'host-test-build')
            run(swift() + ['build', '-c', 'release', '-Xswiftc', '-warnings-as-errors'], 'host-release-build')
            binary_path = run(swift() + ['build', '--show-bin-path'], 'binary-path').strip().splitlines()[-1]
            run([sys.executable, '-B', 'Scripts/check_cli.py', str(Path(binary_path) / 'liquid')], 'host-cli')
            run([sys.executable, '-B', 'Scripts/check_platforms.py'], 'platforms')
        elif args.lane == 'matched-performance':
            run([sys.executable, '-B', 'Scripts/compare_benchmarks.py'], 'matched-benchmarks')
        elif args.lane == 'wasi':
            run([sys.executable, '-B', 'Scripts/check_wasi.py'], 'wasi')
        elif args.lane == 'archive':
            run([sys.executable, '-B', 'Scripts/check_archive.py'], 'archive')
        else:
            run(swift() + ['run', '-c', 'release', '--package-path', 'Tools/Benchmarks', 'LiquidBenchmarks', str(output / 'benchmarks.json')], 'benchmarks')
            run(swift() + ['run', '-c', 'release', '--package-path', 'Tools/DependencyBenchmarks', 'LiquidDependencyBenchmarks', str(output / 'dependencies.json')], 'dependency-benchmarks')
            run(swift() + ['run', '-c', 'release', '-Xswiftc', '-warnings-as-errors', *KEEP_DEPRECATIONS_WARNINGS, '--package-path', 'Tools/MaintenanceBenchmarks', 'LiquidMaintenanceBenchmarks', str(output / 'maintenance.json')], 'maintenance-benchmarks')
            run([sys.executable, '-B', 'Scripts/maintenance_evidence.py', str(output / 'maintenance.json')], 'maintenance-admission')
        receipt['status'] = 'passed'
    except (RuntimeError, OSError) as error:
        receipt['error'] = str(error)
    receipt['endingSourceRevision'] = source_revision(args.archive_provenance)
    receipt['sourceUnchanged'] = receipt['sources'] == source_snapshot() and receipt['sourceRevision'] == receipt['endingSourceRevision']
    receipt['sourceQualified'] = receipt['sourceUnchanged'] and receipt['sourceRevision']['clean']
    if not receipt['sourceUnchanged']:
        receipt.update(status='failed', error='Source changed during qualification')
    elif args.lane in ['method-drop', 'index-drop', 'boolean-drop', 'number-drop', 'string-drop', 'sequence-drop', 'nested-drop', 'nil-drop', 'opaque-drop', 'error-drop', 'error-drop-inline'] and not receipt['sourceQualified']:
        receipt.update(status='failed', error='Targeted Drop qualification requires a clean committed source')
    (output / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    display = {k: v for k, v in receipt.items() if k not in ['sources', 'commands']}
    if 'testLanes' in display:
        display['testLanes'] = [{k: v for k, v in lane.items() if k != 'functions'} for lane in display['testLanes']]
    print(json.dumps(display, indent=2))
    return 0 if receipt['status'] == 'passed' else 1

if __name__ == '__main__':
    sys.exit(main())
