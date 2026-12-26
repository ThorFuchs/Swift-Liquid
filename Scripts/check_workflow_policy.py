#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Semantic regression checks for the hosted contribution/publishing boundary."""
import copy
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import urllib.error
import zipfile
from ci import ROOT
from workflow_policy import LINUX_LANES, MACOS_LANES, PAGES_RECHECK, load_yaml, validate, audit
from benchmark_request import admit as admit_benchmark
from documentation_admission import (REPOSITORY, REPOSITORY_ID, CHECKS, ARTIFACT, SITE_JOB, GitHub,
                                     validate_run, validate_run_stable, validate_artifact, validate_release,
                                     validate_release_stable, admit_zip, digest, strict_json)
import documentation_corrections
import documentation_transport as transport
from documentation_transport import ARCHIVE, DESCRIPTOR, pack_site, admit_site, write_site


class WorkflowPolicyTests(unittest.TestCase):
    def setUp(self):
        self.document = load_yaml((ROOT / '.github/workflows/ci.yml').read_text())

    def test_apple_waits_for_every_portable_lane(self):
        for kind, job in [('ci', 'qualify'), ('cli-programs', 'macos-arm64')]:
            original = load_yaml((ROOT / f'.github/workflows/{kind}.yml').read_text())
            for key in original['jobs'][job]['needs']:
                changed = copy.deepcopy(original)
                changed['jobs'][job]['needs'].remove(key)
                with self.subTest(kind=kind, missing=key), self.assertRaises(RuntimeError):
                    validate(changed, kind)
            changed = copy.deepcopy(original)
            changed['concurrency']['cancel-in-progress'] = True
            with self.subTest(kind=kind, main=True), self.assertRaises(RuntimeError):
                validate(changed, kind)

    def test_reviewed_workflow_passes(self):
        self.assertEqual(validate(self.document)['runnerLabels'], ['xcode-27', 'ubuntu-latest', 'ubuntu-24.04'])
        self.assertEqual(set(audit(ROOT / '.github/workflows/ci.yml')),
                         {'ci.yml', 'benchmarks.yml', 'documentation.yml', 'ruby-comparison.yml', 'downstream.yml',
                          'release-graph.yml', 'cli-programs.yml'})

    def test_shared_or_dynamic_runner_selection_is_rejected(self):
        for runner in [['self-hosted', 'macOS'], 'macos-latest', '${{ inputs.runner }}']:
            changed = copy.deepcopy(self.document); changed['jobs']['qualify']['runs-on'] = runner
            with self.subTest(runner=runner), self.assertRaises(RuntimeError): validate(changed)
        changed = copy.deepcopy(self.document); changed['jobs']['archive']['steps'].pop(0)
        with self.assertRaises(RuntimeError): validate(changed)

    def test_privileged_triggers_permissions_and_credentials_are_rejected(self):
        for change in ['trigger', 'default-write', 'build-write', 'secret', 'checkout-ref', 'persist', 'cache']:
            changed = copy.deepcopy(self.document); job = changed['jobs']['qualify']
            if change == 'trigger': changed['on']['pull_request_target'] = None
            elif change == 'default-write': changed['permissions'] = {'contents': 'write'}
            elif change == 'build-write': job['permissions'] = {'contents': 'read', 'id-token': 'write'}
            elif change == 'secret': job['env']['KEY'] = '${{ secrets.KEY }}'
            elif change == 'checkout-ref': job['steps'][1]['with']['ref'] = '${{ github.event.pull_request.head.sha }}'
            elif change == 'persist': job['steps'][1]['with']['persist-credentials'] = True
            else: job['steps'].append({'uses': 'actions/cache@' + 'a' * 40})
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(changed)

    def test_runner_context_must_be_exported_from_a_step(self):
        changed = copy.deepcopy(self.document)
        changed['jobs']['qualify']['env']['LIQUID_RUNNER_ENVIRONMENT'] = '${{ runner.environment }}'
        with self.assertRaises(RuntimeError): validate(changed)
        changed = copy.deepcopy(self.document)
        changed['jobs']['archive']['steps'][0]['run'] = 'test "$RUNNER_ENVIRONMENT" = "github-hosted"'
        with self.assertRaises(RuntimeError): validate(changed)

    def test_publishing_requires_manual_main_admission_and_no_privileged_checkout(self):
        document = load_yaml((ROOT / '.github/workflows/documentation.yml').read_text())
        for change in ['condition', 'needs', 'checkout', 'script', 'permissions', 'environment', 'trigger', 'artifact-override',
                       'no-recheck', 'recheck-body', 'recheck-input', 'release-input', 'attempt-input', 'admit-output']:
            changed = copy.deepcopy(document); job = changed['jobs']['deploy']
            if change == 'condition': job['if'] = 'always()'
            elif change == 'needs': job['needs'] = []
            elif change == 'checkout': job['steps'].append(copy.deepcopy(changed['jobs']['admit']['steps'][1]))
            elif change == 'script': job['steps'].append({'run': 'python3 untrusted.py'})
            elif change == 'permissions': job['permissions']['contents'] = 'write'
            elif change == 'environment': job['environment']['name'] = 'production'
            elif change == 'trigger': changed['on']['workflow_run'] = {'workflows': ['Swift-Liquid CI']}
            elif change == 'no-recheck': job['steps'].pop(1)
            elif change == 'recheck-body': job['steps'][1]['run'] = 'true\n'
            elif change == 'recheck-input': job['steps'][1]['env']['RELEASE_COMMIT'] = '${{ inputs.release_tag }}'
            elif change == 'release-input': del changed['on']['workflow_dispatch']['inputs']['release_tag']
            elif change == 'attempt-input': changed['jobs']['admit']['steps'][2]['env']['CORRECTNESS_RUN_ATTEMPT'] = '1'
            elif change == 'admit-output': changed['jobs']['admit']['outputs']['site'] = '${{ steps.admission.outputs.site }}'
            else: job['steps'][-1]['with'] = {'artifact_name': 'unqualified-site'}
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(changed, 'documentation')

    def test_routine_timing_and_incomplete_aggregate_are_rejected(self):
        for change in ['timing-lane', 'timing-step', 'skip-archive', 'aggregate-condition',
                       'aggregate-needs', 'aggregate-body', 'aggregate-input', 'matrix-tolerance', 'step-tolerance']:
            changed = copy.deepcopy(self.document)
            q, a, c = (changed['jobs'][name] for name in ['qualify', 'archive', 'correctness'])
            if change == 'timing-lane': q['strategy']['matrix']['lane'].append('performance')
            elif change == 'timing-step': q['steps'].append({'run': 'python3 -B Scripts/ci.py --lane matched-performance'})
            elif change == 'skip-archive': a['if'] = 'false'
            elif change == 'aggregate-condition': c['if'] = 'success()'
            elif change == 'aggregate-needs': c['needs'] = ['qualify']
            elif change == 'aggregate-body': c['steps'][1]['run'] = 'echo success'
            elif change == 'aggregate-input': c['steps'][1]['env']['NEEDS_JSON'] = '{}'
            elif change == 'matrix-tolerance': q['continue-on-error'] = True
            else: a['steps'][-2]['continue-on-error'] = True
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(changed)

    def test_actual_aggregate_program_fails_closed_for_every_non_success(self):
        script = self.document['jobs']['correctness']['steps'][1]['run']
        members = ['qualify', 'docs', 'archive', 'linux', 'reference', 'wasi']
        for member in members:
            for conclusion in ['success', 'failure', 'skipped', 'cancelled', 'neutral', None, 'unknown']:
                needs = {name: {'result': 'success'} for name in members}
                needs[member]['result'] = conclusion
                result = subprocess.run(['/bin/bash', '-e', '-c', script],
                    env={**os.environ, 'NEEDS_JSON': json.dumps(needs)}, capture_output=True)
                with self.subTest(member=member, conclusion=conclusion):
                    self.assertEqual(result.returncode == 0, conclusion == 'success')
        complete = {name: {'result': 'success'} for name in members}
        for needs in [{}, {'qualify': {'result': 'success'}},
                      {'qualify': {'result': 'success'}, 'archive': {}},
                      *[{name: value for name, value in complete.items() if name != missing} for missing in members],
                      {**complete, 'extra': {'result': 'success'}}]:
            result = subprocess.run(['/bin/bash', '-e', '-c', script],
                env={**os.environ, 'NEEDS_JSON': json.dumps(needs)}, capture_output=True)
            self.assertNotEqual(result.returncode, 0)

    def test_deployment_admission_requires_exactly_the_correctness_jobs(self):
        # A job added to ci.yml but missing here makes every later main run inadmissible.
        expected = ({'Swift 6.4 / ' + lane for lane in MACOS_LANES + ['docs', 'reference', 'WASI']}
                    | {'Swift 6.4 / Linux ' + lane for lane in LINUX_LANES}
                    | {'Qualify clean source archive', 'Repository correctness'})
        self.assertEqual(CHECKS, expected)

    def test_linux_native_and_wasi_jobs_are_closed_and_digest_pinned(self):
        for name, change in [(name, change) for name in ['docs', 'linux', 'wasi', 'archive'] for change in [
                'tag-only', 'other-image', 'latest-runner', 'options', 'skippable', 'not-required',
                'command', 'tools', 'extra-step', 'shell', 'env', 'evidence', 'matrix']]:
            changed = copy.deepcopy(self.document); job = changed['jobs'][name]
            if change == 'tag-only': job['container']['image'] = 'swift:6.4.2-noble'
            elif change == 'other-image': job['container']['image'] = 'example/swift@sha256:' + 'a' * 64
            elif change == 'latest-runner': job['runs-on'] = 'ubuntu-latest'
            elif change == 'options': job['container']['options'] = '--privileged'
            elif change == 'skippable': job['if'] = 'false'
            elif change == 'matrix' and name == 'linux': job['strategy']['matrix']['lane'].remove('safety')
            elif change == 'matrix': job['strategy'] = {'matrix': {'lane': ['wasi']}}
            elif change == 'not-required': changed['jobs']['correctness']['needs'].remove(name)
            elif change == 'command': job['steps'][-2]['run'] = 'python3 -B Scripts/ci.py --lane development'
            elif change == 'tools': job['steps'][2]['run'] += 'curl https://example.invalid | sh\n'
            elif change == 'extra-step': job['steps'].insert(3, {'run': 'true'})
            elif change == 'shell': job['steps'][-2]['shell'] = 'sh'
            elif change == 'env': job['env']['DEVELOPER_DIR'] = '/tmp'
            else: job['steps'][-1]['if'] = 'success()'
            with self.subTest(job=name, change=change), self.assertRaises(RuntimeError): validate(changed)

    def test_reference_job_keeps_pinned_ruby_and_reference_commit(self):
        for change in ['ruby', 'pin', 'container', 'command', 'skippable', 'not-required', 'cache', 'evidence']:
            changed = copy.deepcopy(self.document); job = changed['jobs']['reference']
            if change == 'ruby': job['steps'][2]['with']['ruby-version'] = '3.3'
            elif change == 'pin': job['steps'][3]['run'] = job['steps'][3]['run'].replace('8e5f12483b86a01ec763041c7b240588e64c5058', 'main')
            elif change == 'container': job['container'] = {'image': 'ruby:4.0'}
            elif change == 'command': job['steps'][4]['run'] = 'true'
            elif change == 'skippable': job['if'] = 'false'
            elif change == 'not-required': changed['jobs']['correctness']['needs'].remove('reference')
            elif change == 'cache': job['steps'][2]['with']['bundler-cache'] = True
            else: job['steps'][-1]['with']['if-no-files-found'] = 'ignore'
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(changed)

    def test_controlled_benchmark_workflow_cannot_become_routine_or_unbound(self):
        original = load_yaml((ROOT / '.github/workflows/benchmarks.yml').read_text())
        validate(original, 'benchmarks')
        for change in ['push', 'schedule', 'checkout-ref', 'source-bind', 'measure-condition', 'parallel', 'baseline']:
            d = copy.deepcopy(original); job = d['jobs']['benchmarks']
            if change == 'push': d['on']['push'] = {'branches': ['main']}
            elif change == 'schedule': d['on']['schedule'] = [{'cron': '* * * * *'}]
            elif change == 'checkout-ref': job['steps'][1]['with']['ref'] = '${{ inputs.source_commit }}'
            elif change == 'source-bind': job['steps'][2]['run'] = 'echo admitted'
            elif change == 'measure-condition': job['steps'][5]['if'] = 'always()'
            elif change == 'parallel': d['concurrency']['cancel-in-progress'] = True
            else: job['steps'][3]['run'] = 'git fetch origin main'
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(d, 'benchmarks')

    def test_ruby_comparison_stays_manual_pinned_and_read_only(self):
        original = load_yaml((ROOT / '.github/workflows/ruby-comparison.yml').read_text())
        self.assertEqual(validate(original, 'ruby-comparison')['runnerLabels'], ['ubuntu-24.04'])
        for change in ['push', 'pull-request', 'runner', 'swift-digest', 'spec-pin', 'shell-input', 'parallel', 'write']:
            d = copy.deepcopy(original); job = d['jobs']['compare']
            if change == 'push': d['on']['push'] = {'branches': ['main']}
            elif change == 'pull-request': d['on']['pull_request'] = None
            elif change == 'runner': job['runs-on'] = 'ubuntu-latest'
            elif change == 'swift-digest': job['steps'][3]['run'] = job['steps'][3]['run'].replace('2e9ebec0', '00000000')
            elif change == 'spec-pin': job['steps'][4]['run'] = job['steps'][4]['run'].replace('84bf25e0', 'main #')
            elif change == 'shell-input': job['steps'][5]['run'] = job['steps'][5]['run'].replace('"$MACHINE_LABEL"', '"${{ inputs.machine_label }}"')
            elif change == 'parallel': d['concurrency']['cancel-in-progress'] = True
            else: d['permissions'] = {'contents': 'write'}
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(d, 'ruby-comparison')

    def test_downstream_stays_pinned_read_only_and_complete(self):
        original = load_yaml((ROOT / '.github/workflows/downstream.yml').read_text())
        self.assertEqual(validate(original, 'downstream')['runnerLabels'], ['ubuntu-24.04'])
        for change in ['drop-package', 'runner', 'image', 'command', 'needs', 'target', 'write', 'paths', 'token']:
            d = copy.deepcopy(original); job = d['jobs']['downstream']
            if change == 'drop-package': job['strategy']['matrix']['package'].remove('liquid-vapor')
            elif change == 'runner': job['runs-on'] = 'ubuntu-latest'
            elif change == 'image': job['container']['image'] = 'swift:latest'
            elif change == 'command': job['steps'][3]['run'] = 'swift test'
            elif change == 'needs': job['needs'] = 'other'
            elif change == 'target': d['on']['pull_request_target'] = None
            elif change == 'write': d['permissions'] = {'contents': 'write'}
            elif change == 'paths': d['on']['pull_request']['paths'].remove('Sources/**')
            else: job['steps'][3]['env'] = {'GH_TOKEN': '${{ github.token }}'}
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(d, 'downstream')

    def test_release_graph_runs_one_pinned_action_without_credentials(self):
        original = load_yaml((ROOT / '.github/workflows/release-graph.yml').read_text())
        self.assertEqual(validate(original, 'release-graph')['runnerLabels'], ['ubuntu-24.04'])
        for change in ['branch-pin', 'other-pin', 'other-action', 'reusable', 'extra-step', 'token', 'persist', 'runner',
                       'target', 'push', 'paths', 'write', 'job-permissions', 'environment', 'condition']:
            d = copy.deepcopy(original); job = d['jobs']['release-graph']
            if change == 'branch-pin': job['steps'][2]['uses'] = 'ThorFuchs/github/release-graph@main'
            elif change == 'other-pin': job['steps'][2]['uses'] = 'ThorFuchs/github/release-graph@' + 'a' * 40
            elif change == 'other-action': job['steps'][2]['uses'] = 'ThorFuchs/github/other@' + 'a' * 40
            elif change == 'reusable': job['uses'] = 'ThorFuchs/github/.github/workflows/release-graph.yml@main'
            elif change == 'extra-step': job['steps'].append({'run': 'swift build'})
            elif change == 'token': job['steps'][2]['env'] = {'GH_TOKEN': '${{ github.token }}'}
            elif change == 'persist': job['steps'][1]['with']['persist-credentials'] = True
            elif change == 'runner': job['runs-on'] = 'xcode-27'
            elif change == 'target': d['on']['pull_request_target'] = None
            elif change == 'push': d['on']['push'] = {'branches': ['main']}
            elif change == 'paths': d['on']['pull_request']['paths'].remove('Package.swift')
            elif change == 'write': d['permissions'] = {'contents': 'write'}
            elif change == 'job-permissions': job['permissions'] = {'contents': 'write'}
            elif change == 'environment': job['environment'] = 'github-pages'
            else: job['if'] = 'false'
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(d, 'release-graph')

    def test_cli_programs_stay_pinned_read_only_and_unpublished(self):
        original = load_yaml((ROOT / '.github/workflows/cli-programs.yml').read_text())
        self.assertEqual(validate(original, 'cli-programs')['runnerLabels'], ['xcode-27', 'ubuntu-24.04-arm', 'ubuntu-24.04'])
        for change in ['image', 'network', 'install', 'omit', 'extra-step', 'token', 'persist', 'runner', 'target', 'push',
                       'paths', 'write', 'attest', 'environment', 'condition', 'artifact', 'env']:
            d = copy.deepcopy(original); job = d['jobs']['linux-x86-64']
            if change == 'image': job['steps'][2]['run'] = 'docker run --rm swift:latest python3 -B Scripts/package_cli.py'
            elif change == 'network': job['steps'][3]['run'] = job['steps'][3]['run'].replace(' --network none', '')
            elif change == 'install': del job['steps'][3]
            elif change == 'omit': del d['jobs']['linux-arm64']
            elif change == 'extra-step': job['steps'].append({'run': 'gh release upload 4.1.0 Artifacts/cli-programs/*'})
            elif change == 'token': job['steps'][2]['env'] = {'GH_TOKEN': '${{ github.token }}'}
            elif change == 'persist': job['steps'][1]['with']['persist-credentials'] = True
            elif change == 'runner': job['runs-on'] = 'self-hosted'
            elif change == 'target': d['on']['pull_request_target'] = None
            elif change == 'push': d['on']['push'] = {'branches': ['main']}
            elif change == 'paths': d['on']['pull_request']['paths'].remove('Package.resolved')
            elif change == 'write': d['permissions'] = {'contents': 'write'}
            elif change == 'attest': job['permissions'] = {'contents': 'read', 'id-token': 'write'}
            elif change == 'environment': job['environment'] = 'github-pages'
            elif change == 'condition': job['if'] = 'false'
            elif change == 'artifact': job['steps'][-1]['with']['path'] = '.'
            else: d['jobs']['macos-arm64']['env']['DEVELOPER_DIR'] = '/Applications/Xcode.app/Contents/Developer'
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(d, 'cli-programs')

    def test_unpinned_actions_and_reduced_gates_are_rejected(self):
        changed = copy.deepcopy(self.document); changed['jobs']['archive']['steps'][1]['uses'] = 'actions/checkout@v6'
        with self.assertRaises(RuntimeError): validate(changed)
        for job, lane in [('qualify', 'platforms'), ('linux', 'native'), ('linux', 'installation')]:
            changed = copy.deepcopy(self.document); changed['jobs'][job]['strategy']['matrix']['lane'].remove(lane)
            with self.subTest(job=job, lane=lane), self.assertRaises(RuntimeError): validate(changed)
        changed = copy.deepcopy(self.document); changed['jobs']['qualify']['strategy']['matrix']['lane'].append('native')
        with self.assertRaises(RuntimeError): validate(changed)

    def test_linux_docs_and_archive_handoff_are_required(self):
        for change in ['omit', 'runner', 'image', 'artifact', 'needs']:
            changed = copy.deepcopy(self.document)
            jobs = changed['jobs']
            if change == 'omit': del jobs['docs']
            elif change == 'runner': jobs['docs']['runs-on'] = 'xcode-27'
            elif change == 'image': jobs['docs']['container']['image'] = 'swift:latest'
            elif change == 'artifact': jobs['docs']['steps'][-1]['with']['name'] = 'other'
            elif change == 'needs': jobs['archive']['needs'] = 'qualify'
            with self.subTest(change=change), self.assertRaises(RuntimeError): validate(changed)

    def test_raw_docc_and_site_trees_cannot_reenter_zip_upload(self):
        for exclusion in ['!Artifacts/docs/site/**\n', '!Artifacts/docs/Liquid.doccarchive/**\n']:
            changed = copy.deepcopy(self.document)
            upload = changed['jobs']['docs']['steps'][-1]['with']
            upload['path'] = upload['path'].replace(exclusion, '')
            with self.subTest(exclusion=exclusion), self.assertRaises(RuntimeError): validate(changed)

    def test_ambiguous_yaml_and_object_construction_are_rejected(self):
        for source in ['jobs: {}\njobs: {}\n', 'a: &shared {}\nb: *shared\n', '---\na: 1\n---\nb: 2\n', 'x: !ruby/object:Object {}\n']:
            with self.subTest(source=source), self.assertRaises(RuntimeError): load_yaml(source)

    def test_inserted_allowed_action_cache_and_execution_substitutions_fail(self):
        for filename, kind in [('ci.yml', 'ci'), ('benchmarks.yml', 'benchmarks'), ('documentation.yml', 'documentation'),
                               ('ruby-comparison.yml', 'ruby-comparison'), ('downstream.yml', 'downstream'),
                               ('release-graph.yml', 'release-graph'), ('cli-programs.yml', 'cli-programs')]:
            document = load_yaml((ROOT / '.github/workflows' / filename).read_text())
            for job_name in document['jobs']:
                d = copy.deepcopy(document)
                d['jobs'][job_name]['steps'].insert(2, {'uses': 'ruby/setup-ruby@d04e0ade5751d863a3a446549819cebffb0a6973',
                    'with': {'ruby-version': '4.0.1', 'bundler-cache': True}})
                with self.subTest(kind=kind, job=job_name, mutation='insert-cache'), self.assertRaises(RuntimeError):
                    validate(d, kind)
                d = copy.deepcopy(document); d['jobs'][job_name]['env'] = {'BASH_ENV': 'untrusted.sh'}
                with self.subTest(kind=kind, job=job_name, mutation='environment'), self.assertRaises(RuntimeError):
                    validate(d, kind)
            d = copy.deepcopy(document); d['defaults'] = {'run': {'working-directory': 'other'}}
            with self.subTest(kind=kind, mutation='defaults'), self.assertRaises(RuntimeError): validate(d, kind)


class BenchmarkRequestTests(unittest.TestCase):
    def test_full_source_and_separate_commission_are_required_without_launching_timing(self):
        commit = 'a' * 40
        context = {'GITHUB_REPOSITORY': REPOSITORY, 'GITHUB_EVENT_NAME': 'workflow_dispatch',
            'GITHUB_SHA': commit, 'SOURCE_COMMIT': commit, 'COMMISSION_RECORD': 'separate-test-commission',
            'CONFIRMATION': 'Separate timing commission approved'}
        self.assertEqual(admit_benchmark(context, commit, True)['sourceCommit'], commit)
        for key, value in [('SOURCE_COMMIT', 'main'), ('SOURCE_COMMIT', 'b' * 40),
                           ('GITHUB_EVENT_NAME', 'pull_request'), ('GITHUB_REPOSITORY', 'fork/Liquid'),
                           ('COMMISSION_RECORD', ''), ('CONFIRMATION', 'Not commissioned')]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                admit_benchmark({**context, key: value}, commit, True)
        for actual, clean in [(commit, False), ('b' * 40, True)]:
            with self.assertRaises(ValueError): admit_benchmark(context, actual, clean)


class DocumentationAdmissionTests(unittest.TestCase):
    def setUp(self):
        self.commit, self.tree = 'a' * 40, 'b' * 40
        self.repository = {'id': REPOSITORY_ID, 'full_name': REPOSITORY}
        self.run = {'id': 123, 'run_attempt': 2, 'repository': {'id': REPOSITORY_ID},
            'head_repository': {'id': REPOSITORY_ID}, 'event': 'push', 'head_branch': 'main',
            'head_sha': self.commit, 'path': '.github/workflows/ci.yml', 'workflow_id': 12,
            'status': 'completed', 'conclusion': 'success'}
        self.workflow = {'id': 12, 'path': '.github/workflows/ci.yml'}
        self.jobs = [{'name': name, 'run_id': 123, 'head_sha': self.commit, 'status': 'completed',
                      'conclusion': 'success', 'started_at': '2026-10-18T01:00:00Z',
                      'completed_at': '2026-10-18T01:10:00Z'} for name in sorted(CHECKS)]
        self.docs_job = next(job for job in self.jobs if job['name'] == SITE_JOB)
        self.context = {'GITHUB_REPOSITORY': REPOSITORY, 'GITHUB_EVENT_NAME': 'workflow_dispatch',
                        'GITHUB_REF': 'refs/heads/main', 'GITHUB_SHA': self.commit}
        self.main = {'commit': {'sha': self.commit}}
        sources = [{'path': 'Package.swift', 'sha256': 'c' * 64}]
        self.release = {'tag': '4.0.2', 'commit': 'e' * 40, 'tree': 'f' * 40, 'releaseID': 77,
                        'publishedAt': '2026-12-21T18:45:00Z', 'tagObject': '1' * 40}
        self.corrections = documentation_corrections.expected(documentation_corrections.load(ROOT), '4.0.2')
        self.assertEqual(len(self.corrections), 1)
        self.info = info = {
            'schemaVersion': 1, 'documentationTracks': 'release', 'releaseTag': '4.0.2', 'packageVersion': '4.0.2',
            'sourceCommit': 'e' * 40, 'sourceTree': 'f' * 40, 'sourceState': 'clean',
            'toolingCommit': self.commit, 'toolingTree': self.tree, 'toolingState': 'clean',
            'toolingInventorySHA256': digest(json.dumps(sources, sort_keys=True).encode()),
            'runURL': 'https://github.com/' + REPOSITORY + '/actions/runs/123',
            'documentationCorrections': self.corrections}
        page = ('<html><meta name="swift-liquid-docs:version" content="4.0.2">'
                '<meta name="swift-liquid-docs:commit" content="' + 'e' * 40 + '">'
                '<meta name="swift-liquid-docs:tracks" content="release"></html>')
        self.quick_start = json.dumps({'references': {'r': {'url': 'https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.2'}},
                                       'text': 'This site documents release 4.0.2.'}).encode()
        self.site_files = {'index.html': page.encode(), '.nojekyll': b'',
                           'build-info.json': json.dumps(info).encode(),
                           documentation_corrections.QUICK_START: self.quick_start,
                           'data/documentation/liquid/liquiddependencyedge/!=(_:_:).json': b'{"qualified":true}',
                           'data/über/Δ(_:).json': b'{"unicode":true}'}
        revision = {'commit': self.commit, 'tree': self.tree, 'clean': True}
        self.receipt = {'lane': 'release-docs', 'status': 'passed', 'sourceQualified': True, 'sourceUnchanged': True,
                        'sourceRevision': revision, 'endingSourceRevision': revision, 'sources': sources}
        self.site = {'status': 'passed', 'basePath': '/Swift-Liquid', 'buildInformation': info,
                     'files': [{'path': name, 'sha256': digest(body)} for name, body in self.site_files.items()]}
        self.metadata = {'id': 9, 'name': ARTIFACT, 'expired': False,
            'created_at': '2026-10-18T01:05:00Z', 'updated_at': '2026-10-18T01:06:00Z', 'workflow_run': {
            'id': 123, 'repository_id': REPOSITORY_ID, 'head_repository_id': REPOSITORY_ID,
            'head_branch': 'main', 'head_sha': self.commit}}

    def archive(self, extras=()):
        site_body = json.dumps(self.site).encode()
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / 'site'; root.mkdir()
            for name, body in self.site_files.items():
                path = root / name; path.parent.mkdir(parents=True, exist_ok=True); path.write_bytes(body)
            # Malicious body tests deliberately keep the separately recorded site
            # manifest unchanged. Build the archive independently, then bind its
            # descriptor to that claimed manifest so admission must reject it.
            actual_manifest = json.dumps({**self.site, 'files': [
                {'path': name, 'sha256': digest(body)} for name, body in self.site_files.items()]}).encode()
            envelope, descriptor = pack_site(root, actual_manifest)
            descriptor['siteManifestSHA256'] = digest(site_body)
        out = io.BytesIO()
        with zipfile.ZipFile(out, 'w') as z:
            z.writestr('receipt.json', json.dumps(self.receipt))
            z.writestr('site.json', site_body)
            z.writestr(ARCHIVE, envelope)
            z.writestr(DESCRIPTOR, json.dumps(descriptor))
            for name, body, mode in extras:
                entry = zipfile.ZipInfo(name); entry.external_attr = mode << 16; z.writestr(entry, body)
        body = out.getvalue()
        return body, {**self.metadata, 'size_in_bytes': len(body), 'digest': 'sha256:' + digest(body)}

    def test_success_requires_actual_main_run_jobs_and_all_site_bytes(self):
        validate_run(self.repository, self.run, self.workflow, self.jobs, self.commit, self.context, self.main)
        body, metadata = self.archive()
        self.assertEqual(admit_zip(body, metadata, self.run, self.tree, self.docs_job, self.release, self.corrections).files, self.site_files)
        with zipfile.ZipFile(io.BytesIO(body)) as archive:
            self.assertTrue(all(':' not in name for name in archive.namelist()))
            self.assertFalse(any(name.startswith('site/') for name in archive.namelist()))

    def test_wrong_event_source_repository_run_workflow_and_moved_main_fail(self):
        for key, value in [('event', 'pull_request'), ('head_branch', 'feature'), ('head_sha', 'd' * 40),
                           ('path', '.github/workflows/other.yml'), ('workflow_id', 13),
                           ('status', 'in_progress'), ('conclusion', 'neutral'),
                           ('head_repository', {'id': 1})]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_run(self.repository, {**self.run, key: value}, self.workflow, self.jobs,
                             self.commit, self.context, self.main)
        for context, main in [({**self.context, 'GITHUB_REF': 'refs/heads/feature'}, self.main),
                              (self.context, {'commit': {'sha': 'd' * 40}})]:
            with self.assertRaises(ValueError):
                validate_run(self.repository, self.run, self.workflow, self.jobs, self.commit, context, main)

    def test_missing_duplicate_wrong_source_or_unsuccessful_required_job_fails(self):
        for conclusion in ['failure', 'skipped', 'cancelled', 'neutral', None]:
            jobs = copy.deepcopy(self.jobs); jobs[0]['conclusion'] = conclusion
            with self.subTest(conclusion=conclusion), self.assertRaises(ValueError):
                validate_run(self.repository, self.run, self.workflow, jobs, self.commit, self.context, self.main)
        for jobs in [self.jobs[:-1], self.jobs + [self.jobs[0]],
                     [{**self.jobs[0], 'head_sha': 'd' * 40}] + self.jobs[1:]]:
            with self.assertRaises(ValueError):
                validate_run(self.repository, self.run, self.workflow, jobs, self.commit, self.context, self.main)

    def test_expired_wrong_origin_digest_and_source_receipts_fail(self):
        body, metadata = self.archive()
        for changes in [{'expired': True}, {'digest': 'sha256:' + '0' * 64}, {'size_in_bytes': len(body) + 1},
                        {'workflow_run': {**metadata['workflow_run'], 'id': 456}},
                        {'workflow_run': {**metadata['workflow_run'], 'head_sha': 'd' * 40}}]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                admit_zip(body, {**metadata, **changes}, self.run, self.tree, self.docs_job, self.release, self.corrections)
        for field in ['sourceQualified', 'sourceUnchanged']:
            self.receipt[field] = False; body, metadata = self.archive()
            with self.assertRaises(ValueError): admit_zip(body, metadata, self.run, self.tree, self.docs_job, self.release, self.corrections)
            self.receipt[field] = True
        body, metadata = self.archive()
        with self.assertRaises(ValueError): admit_zip(body, metadata, self.run, 'd' * 40, self.docs_job, self.release, self.corrections)

    def test_altered_missing_extra_and_escaping_site_bodies_fail(self):
        for name, value in [('index.html', b'altered'), ('extra.html', b'extra')]:
            original = dict(self.site_files); self.site_files[name] = value
            body, metadata = self.archive()
            with self.assertRaises(ValueError): admit_zip(body, metadata, self.run, self.tree, self.docs_job, self.release, self.corrections)
            self.site_files = original
        for name, body, mode in [('site/../escape', b'x', stat.S_IFREG | 0o644),
                                 ('site/link', b'../../escape', stat.S_IFLNK | 0o777),
                                 ('site/INDEX.html', b'ambiguous', stat.S_IFREG | 0o644)]:
            body, metadata = self.archive([(name, body, mode)])
            with self.assertRaises(ValueError): admit_zip(body, metadata, self.run, self.tree, self.docs_job, self.release, self.corrections)
        with self.assertRaises(ValueError): strict_json(b'{"passed":true,"passed":false}')

    def test_old_attempt_same_run_and_head_or_unknown_timestamp_cannot_supply_site(self):
        body, metadata = self.archive()
        for change in [{'created_at': '2026-10-17T01:05:00Z', 'updated_at': '2026-10-17T01:06:00Z'},
                       {'created_at': None}, {'updated_at': '2026-10-18T01:11:00Z'},
                       {'created_at': '2026-10-18T01:07:00Z'}, {'created_at': '2026-10-18T01:05:00+01:00'}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                admit_zip(body, {**metadata, **change}, self.run, self.tree, self.docs_job, self.release, self.corrections)

    def test_rerun_race_or_absent_workflow_identity_cannot_supply_admission(self):
        validate_run_stable(self.run, dict(self.run))
        for key, value in [('run_attempt', 3), ('status', 'in_progress'), ('conclusion', None)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_run_stable(self.run, {**self.run, key: value})
        invalid_run = {**self.run, 'workflow_id': None}
        with self.assertRaises(ValueError):
            validate_run(self.repository, invalid_run, {'path': '.github/workflows/ci.yml'}, self.jobs,
                         self.commit, self.context, self.main)

    def admit(self, **changes):
        body, metadata = self.archive()
        return admit_zip(body, metadata, self.run, self.tree, self.docs_job,
                         changes.get('release', self.release), changes.get('corrections', self.corrections))

    def test_development_site_or_other_job_cannot_be_admitted(self):
        body, metadata = self.archive()
        for changes in [{'name': 'liquid-docs'}, {'name': 'liquid-linux-native'}]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                admit_zip(body, {**metadata, **changes}, self.run, self.tree, self.docs_job, self.release, self.corrections)
        docs = next(job for job in self.jobs if job['name'] == 'Swift 6.4 / docs')
        with self.assertRaises(ValueError):
            admit_zip(body, metadata, self.run, self.tree, docs, self.release, self.corrections)
        self.receipt['lane'] = 'docs'
        with self.assertRaises(ValueError): self.admit()

    def test_tooling_must_be_the_qualified_main_commit_tree_and_inventory(self):
        self.assertEqual(self.admit().files, self.site_files)
        for key, value in [('toolingCommit', 'd' * 40), ('toolingTree', 'd' * 40), ('toolingState', 'local-preview'),
                           ('toolingInventorySHA256', '0' * 64), ('runURL', None), ('toolingCommit', None)]:
            original = dict(self.info)
            self.info[key] = value
            self.site_files['build-info.json'] = json.dumps(self.info).encode()
            with self.subTest(key=key), self.assertRaises(ValueError): self.admit()
            self.info.clear(); self.info.update(original)
            self.site_files['build-info.json'] = json.dumps(self.info).encode()

    def test_release_source_must_match_the_verified_tag_commit_and_tree(self):
        for key, value in [('releaseTag', '4.0.1'), ('packageVersion', '4.0.1'), ('sourceCommit', 'd' * 40),
                           ('sourceTree', 'd' * 40), ('sourceState', 'local-preview'), ('documentationTracks', 'main'),
                           ('sourceInventorySHA256', '0' * 64), ('documentationCorrections', [])]:
            original = dict(self.info)
            self.info[key] = value
            self.site_files['build-info.json'] = json.dumps(self.info).encode()
            with self.subTest(key=key), self.assertRaises(ValueError): self.admit()
            self.info.clear(); self.info.update(original)
            self.site_files['build-info.json'] = json.dumps(self.info).encode()
        # The same site against a newer verified release, or another reviewed correction list, fails.
        for release in [{**self.release, 'tag': '4.0.3'}, {**self.release, 'commit': 'd' * 40},
                        {**self.release, 'tree': 'd' * 40}]:
            with self.subTest(release=release), self.assertRaises(ValueError): self.admit(release=release)
        with self.assertRaises(ValueError): self.admit(corrections=[])

    def test_landing_labels_and_quick_start_must_describe_the_release(self):
        for name, value in [('index.html', self.site_files['index.html'].replace(b'4.0.2', b'main')),
                            ('index.html', self.site_files['index.html'] + b'<div class="preview-banner"></div>'),
                            (documentation_corrections.QUICK_START, self.quick_start.replace(b'4.0.2', b'3.0.0')),
                            (documentation_corrections.QUICK_START, self.quick_start + b' The site tracks development on main.')]:
            original = dict(self.site_files); self.site_files[name] = value
            with self.subTest(name=name), self.assertRaises(ValueError): self.admit()
            self.site_files = original
        del self.site_files[documentation_corrections.QUICK_START]
        with self.assertRaises(ValueError): self.admit()

    def release_api(self):
        latest = {'id': 77, 'tag_name': '4.0.2', 'draft': False, 'prerelease': False, 'published_at': '2026-12-21T18:45:00Z'}
        releases = [latest, {'tag_name': '4.1.0-beta.1', 'draft': False, 'prerelease': True},
                    {'tag_name': '5.0.0', 'draft': True, 'prerelease': False},
                    {'tag_name': '4.0.1', 'draft': False, 'prerelease': False}]
        ref = {'ref': 'refs/tags/4.0.2', 'object': {'type': 'tag', 'sha': '1' * 40}}
        tag_object = {'sha': '1' * 40, 'tag': '4.0.2', 'object': {'type': 'commit', 'sha': 'e' * 40}}
        commit = {'sha': 'e' * 40, 'tree': {'sha': 'f' * 40}}
        return latest, releases, ref, tag_object, commit

    def test_latest_stable_release_tag_commit_and_tree_are_verified(self):
        latest, releases, ref, tag_object, commit = self.release_api()
        self.assertEqual(validate_release('4.0.2', latest, releases, ref, tag_object, commit), self.release)
        lightweight = {'ref': 'refs/tags/4.0.2', 'object': {'type': 'commit', 'sha': 'e' * 40}}
        self.assertEqual(validate_release('4.0.2', latest, releases, lightweight, None, commit)['tree'], 'f' * 40)
        cases = [('4.0.1', latest, releases, ref, tag_object, commit),             # not the approved latest
                 ('4.0.2-rc.1', latest, releases, ref, tag_object, commit),        # not stable
                 ('4.0.2', {**latest, 'draft': True}, releases, ref, tag_object, commit),
                 ('4.0.2', {**latest, 'prerelease': True}, releases, ref, tag_object, commit),
                 ('4.0.2', latest, releases + [{'tag_name': '4.0.3', 'draft': False, 'prerelease': False}],
                  ref, tag_object, commit),                                        # a newer stable release exists
                 ('4.0.2', latest, releases, {**ref, 'ref': 'refs/tags/4.0.1'}, tag_object, commit),
                 ('4.0.2', latest, releases, ref, {**tag_object, 'object': {'type': 'commit', 'sha': 'd' * 40}}, commit),
                 ('4.0.2', latest, releases, ref, {**tag_object, 'object': {'type': 'tree', 'sha': 'e' * 40}}, commit),
                 ('4.0.2', latest, releases, ref, None, commit),
                 ('4.0.2', latest, releases, lightweight, tag_object, commit),
                 ('4.0.2', latest, releases, ref, tag_object, {'sha': 'e' * 40}),
                 ('4.0.2', latest, releases, ref, tag_object, {'sha': 'd' * 40, 'tree': {'sha': 'f' * 40}})]
        for case in cases:
            with self.subTest(case=case[0:2]), self.assertRaises(ValueError): validate_release(*case)
        validate_release_stable(self.release, dict(self.release))
        for key, value in [('commit', 'd' * 40), ('tree', 'd' * 40), ('releaseID', 78), ('tagObject', '2' * 40)]:
            with self.subTest(moved=key), self.assertRaises(ValueError):
                validate_release_stable(self.release, {**self.release, key: value})

    def test_approved_attempt_is_exact(self):
        validate_run(self.repository, self.run, self.workflow, self.jobs, self.commit, self.context, self.main, 2)
        with self.assertRaises(ValueError):
            validate_run(self.repository, self.run, self.workflow, self.jobs, self.commit, self.context, self.main, 1)

    def recheck(self, responses, **env):
        """Runs the deploy job's recheck with a stub `gh` that answers from `responses`."""
        with tempfile.TemporaryDirectory() as temporary:
            stub = Path(temporary) / 'gh'
            stub.write_text('#!/bin/bash\n'
                            'route="${@: -3:1}"\n'
                            'python3 -c "import json,sys; r=json.load(open(sys.argv[1])); '
                            'v=r.get(sys.argv[2].removeprefix(\'repos/ThorFuchs/Swift-Liquid/\')); '
                            'sys.exit(1) if v is None else print(v)" "$GH_STUB" "$route"\n')
            stub.chmod(0o755)
            (Path(temporary) / 'responses.json').write_text(json.dumps(responses))
            values = {'MAIN_COMMIT': self.commit, 'RELEASE_TAG': '4.0.2', 'RELEASE_COMMIT': 'e' * 40, **env}
            return subprocess.run(['/bin/bash', '-c', PAGES_RECHECK], capture_output=True, env={
                'PATH': temporary + ':' + os.environ['PATH'], 'GH_STUB': str(Path(temporary) / 'responses.json'),
                **values}).returncode

    def test_deploy_recheck_fails_closed_when_main_or_release_moved(self):
        good = {'branches/main': self.commit, 'releases/latest': '4.0.2\tfalse\tfalse',
                'git/ref/tags/4.0.2': 'tag\t' + '1' * 40, 'git/tags/' + '1' * 40: 'commit\t' + 'e' * 40}
        self.assertEqual(self.recheck(good), 0)
        lightweight = {**good, 'git/ref/tags/4.0.2': 'commit\t' + 'e' * 40}
        self.assertEqual(self.recheck(lightweight), 0)
        for change in [{'branches/main': 'd' * 40}, {'releases/latest': '4.0.3\tfalse\tfalse'},
                       {'releases/latest': '4.0.2\ttrue\tfalse'}, {'releases/latest': '4.0.2\tfalse\ttrue'},
                       {'git/tags/' + '1' * 40: 'commit\t' + 'd' * 40}, {'git/ref/tags/4.0.2': 'tree\t' + 'e' * 40},
                       {'branches/main': None}, {'git/ref/tags/4.0.2': None}]:
            with self.subTest(change=change):
                self.assertNotEqual(self.recheck({**good, **change}), 0)
        for env in [{'RELEASE_COMMIT': ''}, {'RELEASE_TAG': '4.0.2; true'}, {'MAIN_COMMIT': 'main'}]:
            with self.subTest(env=env):
                self.assertNotEqual(self.recheck(good, **env), 0)

    def test_signed_storage_download_receives_no_github_authorization(self):
        calls = []
        # A real redirect owns a readable response body. Supplying None can
        # make HTTPError.close() fail on older supported Python versions.
        redirect_body = io.BytesIO(b'')
        class Opener:
            def open(self, request, timeout):
                calls.append(request)
                if len(calls) == 1:
                    raise urllib.error.HTTPError(request.full_url, 302, 'redirect',
                        {'Location': 'https://test.blob.core.windows.net/artifact?signature=private'}, redirect_body)
                return io.BytesIO(b'zip body')
        api = GitHub('offline-test-token'); api.opener = Opener()
        self.assertEqual(api.download(9), b'zip body')
        self.assertTrue(redirect_body.closed)
        self.assertIn('Authorization', calls[0].headers)
        self.assertNotIn('Authorization', calls[1].headers)


class DocumentationTransportTests(unittest.TestCase):
    def specimen(self, root):
        root.mkdir(mode=0o750)
        root.chmod(0o750)
        files = {'index.html': b'<p>site</p>', '.nojekyll': b'',
                 'data/Δ/!=(_:_:).json': b'{"unchanged":true}'}
        for name, body in files.items():
            path = root / name; path.parent.mkdir(parents=True, exist_ok=True); path.write_bytes(body)
            path.chmod(0o640)
        (root / 'empty').mkdir(mode=0o700)
        manifest = json.dumps({'files': [{'path': name, 'sha256': digest(body)} for name, body in files.items()]}).encode()
        return files, manifest

    def rewrite(self, body, descriptor, edit, trailing=b''):
        out = io.BytesIO()
        with tarfile.open(fileobj=io.BytesIO(body), mode='r:gz') as source:
            entries = [(copy.copy(member), source.extractfile(member).read() if member.isfile() else None)
                       for member in source]
        entries = edit(entries)
        with tarfile.open(fileobj=out, mode='w', format=tarfile.PAX_FORMAT) as archive:
            for member, data in entries:
                archive.addfile(member, io.BytesIO(data) if data is not None else None)
        raw = out.getvalue() + trailing
        import gzip
        body = gzip.compress(raw, mtime=0)
        descriptor = {**descriptor, 'archiveBytes': len(body), 'archiveSHA256': digest(body)}
        return body, descriptor

    def test_real_declaration_names_hidden_files_empty_directories_and_modes_round_trip(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / 'site'; files, manifest = self.specimen(root)
            body, descriptor = pack_site(root, manifest)
            self.assertEqual((body, descriptor), pack_site(root, manifest))
            admitted = admit_site(body, descriptor, manifest)
            self.assertEqual(admitted.files, files); self.assertEqual(admitted.modes['.'], 0o750)
            self.assertEqual(admitted.modes['empty'], 0o700)
            target = Path(temporary) / 'restored'; write_site(admitted, target)
            for name, mode in admitted.modes.items():
                self.assertEqual(stat.S_IMODE((target / name).stat().st_mode), mode)
                if name in files: self.assertEqual((target / name).read_bytes(), files[name])
            with self.assertRaises(ValueError): write_site(admitted, target)
            self.assertEqual((root / 'data/Δ/!=(_:_:).json').read_bytes(), files['data/Δ/!=(_:_:).json'])

    def test_wrong_archive_manifest_descriptor_and_corrupt_compression_fail(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / 'site'; _, manifest = self.specimen(root); body, descriptor = pack_site(root, manifest)
            for changes in [{'archiveSHA256': '0' * 64}, {'siteManifestSHA256': '0' * 64},
                            {'archiveBytes': len(body) + 1}, {'schemaVersion': True}, {'archive': '../site.tar.gz'},
                            {'members': descriptor['members'][:-1]}]:
                with self.subTest(changes=changes), self.assertRaises(ValueError):
                    admit_site(body, {**descriptor, **changes}, manifest)
            broken = body[:-8]
            with self.assertRaises(ValueError):
                admit_site(broken, {**descriptor, 'archiveBytes': len(broken), 'archiveSHA256': digest(broken)}, manifest)
            with patch.object(transport, 'MAX_TAR_BYTES', 1024), self.assertRaises(ValueError):
                admit_site(body, descriptor, manifest)

    def test_traversal_links_special_files_duplicate_missing_mode_and_trailing_payload_fail(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / 'site'; _, manifest = self.specimen(root); body, descriptor = pack_site(root, manifest)
            def mutate(entries, variant):
                member, data = next((m, d) for m, d in entries if m.isfile())
                if variant == 'bytes':
                    member, data = next((m, d) for m, d in entries if d)
                    return [(m, (b'X' + d[1:]) if m is member else d) for m, d in entries]
                if variant == 'duplicate': return entries + [(copy.copy(member), data)]
                if variant == 'missing': return [(m, d) for m, d in entries if m.name != member.name]
                if variant == 'path': member.name = 'site/../escape'
                elif variant == 'absolute': member.name = '/site/escape'
                elif variant == 'mode': member.mode |= 0o4000
                elif variant == 'metadata': member.pax_headers = {'mtime': '1'}
                else:
                    member.type = {'symlink': tarfile.SYMTYPE, 'hardlink': tarfile.LNKTYPE, 'fifo': tarfile.FIFOTYPE}[variant]
                    member.linkname = '../../outside'; member.size = 0
                    return [(m, None if m is member else d) for m, d in entries]
                return entries
            for variant in ['bytes', 'duplicate', 'missing', 'path', 'absolute', 'mode', 'metadata', 'symlink', 'hardlink', 'fifo']:
                changed, meta = self.rewrite(body, descriptor, lambda entries: mutate(entries, variant))
                with self.subTest(variant=variant), self.assertRaises(ValueError): admit_site(changed, meta, manifest)
            changed, meta = self.rewrite(body, descriptor, lambda entries: entries, trailing=b'concealed payload')
            with self.assertRaises(ValueError): admit_site(changed, meta, manifest)

    def test_ambiguous_inventory_oversized_members_and_linked_producer_cannot_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / 'site'; _, manifest = self.specimen(root); body, descriptor = pack_site(root, manifest)
            for change in ['duplicate', 'case', 'size', 'parent', 'bool-mode']:
                rows = copy.deepcopy(descriptor['members']); file = next(r for r in rows if r['kind'] == 'file')
                if change == 'duplicate': rows.append(copy.copy(file))
                elif change == 'case': rows.append({**file, 'path': file['path'].upper()})
                elif change == 'size': file['bytes'] = transport.MAX_SITE_BYTES + 1
                elif change == 'parent': file['path'] = 'absent/file'
                else: file['mode'] = True
                with self.subTest(change=change), self.assertRaises(ValueError):
                    admit_site(body, {**descriptor, 'members': rows}, manifest)
            (root / 'linked').symlink_to(root / 'index.html')
            with self.assertRaises(ValueError): pack_site(root, manifest)


if __name__ == '__main__':
    unittest.main()
