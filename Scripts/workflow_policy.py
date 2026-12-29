# SPDX-License-Identifier: Apache-2.0
"""Audit contribution isolation with Ruby's standard-library YAML parser.

These checks help review repository configuration. GitHub-hosted VM isolation and
repository settings remain the boundary; a PR can edit its own checkout's checks.
"""
import json
from pathlib import Path
import re
import subprocess

PARSER = r'''
require 'yaml'
require 'json'
def inspect_node(node)
  raise 'YAML aliases are not permitted' if node.is_a?(Psych::Nodes::Alias)
  if node.is_a?(Psych::Nodes::Mapping)
    keys = node.children.each_slice(2).map do |key, _|
      raise 'Only scalar YAML keys are permitted' unless key.is_a?(Psych::Nodes::Scalar)
      key.value
    end
    raise 'Duplicate YAML keys' unless keys.uniq.length == keys.length
  end
  (node.children || []).each { |child| inspect_node(child) } if node.respond_to?(:children)
end
source = STDIN.read
stream = Psych.parse_stream(source)
raise 'Exactly one YAML document required' unless stream.children.length == 1
inspect_node(stream)
document = Psych.safe_load(source, aliases: false)
if document.is_a?(Hash) && document.key?(true)
  raise 'Duplicate trigger key' if document.key?('on')
  document['on'] = document.delete(true)
end
puts JSON.generate(document)
'''

HOST_GUARD = {
    'name': 'Require GitHub-hosted isolation',
    'env': {'RUNNER_ENVIRONMENT': '${{ runner.environment }}'},
    'run': 'test "$RUNNER_ENVIRONMENT" = "github-hosted"\n'
           'echo "LIQUID_RUNNER_ENVIRONMENT=$RUNNER_ENVIRONMENT" >> "$GITHUB_ENV"\n'
}
MAIN_DISPATCH = "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main'"
# Platform-independent lanes run on Linux; xcode-27 keeps only Apple-host lanes.
MACOS_LANES = ['platforms']
LINUX_LANES = ['native', 'safety', 'installation', 'swift-json-2', 'api', 'jekyll', 'macros', 'release-docs']
LANES = MACOS_LANES + ['docs', 'reference'] + LINUX_LANES
CI_JOBS = ['qualify', 'docs', 'archive', 'linux', 'reference', 'wasi']
# Known consumers built against this checkout (Scripts/check_downstream.py); not a correctness gate.
DOWNSTREAM_PACKAGES = ['content-collections', 'liquid-vapor', 'liquid-vapor4', 'liquid-hummingbird', 'diagram-engine']
DOWNSTREAM_PATHS = ['Sources/**', 'Package.swift', 'Package.resolved', 'Scripts/check_downstream.py',
                    '.github/workflows/downstream.yml']
# Reads the manifest as text against public tags; not a correctness gate.
RELEASE_GRAPH_PATHS = ['Package.swift', 'Documentation/Releases/*.md', '.github/workflows/release-graph.yml']
# Packs the liquid program for people without Swift; it never publishes and gates nothing.
CLI_PROGRAM_PATHS = ['.github/workflows/cli-programs.yml', 'Scripts/package_cli.py', 'Scripts/test_cli_program.sh',
                     'Package.swift', 'Package.resolved', 'Sources/LiquidCLI/**']
CLI_PROGRAM_RUNNERS = {'linux-x86-64': ('linux-x86_64', 'ubuntu-24.04'), 'linux-arm64': ('linux-arm64', 'ubuntu-24.04-arm'),
                       'macos-arm64': ('macos-arm64', 'xcode-27')}
# Official Swift 6.4.2 RHEL UBI 9 multi-architecture index: glibc 2.34, the oldest supported.
CLI_PROGRAM_BUILD = '''docker run --rm -v "$PWD:/work" -w /work -e PYTHONDONTWRITEBYTECODE \\
  swift@sha256:5408ce10d07548a13a8ac8c7485d10ed3bd2f7740cc01f5e9c0fd3dd38f06705 \\
  python3 -B Scripts/package_cli.py
'''
CLI_PROGRAM_INSTALL = '''for image in \\
  ubuntu@sha256:f8094bc50f643efc04935a4bc01e4050c7e117cfaefc6653c8215aa876f7762f \\
  debian@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c \\
  almalinux@sha256:02df05719ef287ebd0df0a1eedb9172a00bd70703aed7b25660e426b8e0d6047; do
  docker run --rm --network none \\
    -v "$PWD/Scripts/test_cli_program.sh:/test.sh:ro" -v "$PWD/Artifacts/cli-programs:/programs:ro" \\
    "$image" sh -c 'sh /test.sh /programs/swift-liquid-*.tar.gz'
done
'''
CLI_PROGRAM_INSTALL_MACOS = '''rm -rf .build/cli-program-build
sh Scripts/test_cli_program.sh Artifacts/cli-programs/swift-liquid-*.tar.gz
'''
# The privileged Pages job's only command: fresh read-only observations of main and the
# release tag right before deployment. It reads the API only; no source, no artifact.
PAGES_RECHECK = '''set -euo pipefail
api() { gh api -H 'X-GitHub-Api-Version: 2022-11-28' "repos/ThorFuchs/Swift-Liquid/$1" --jq "$2"; }
[[ "$MAIN_COMMIT" =~ ^[0-9a-f]{40}$ && "$RELEASE_COMMIT" =~ ^[0-9a-f]{40}$ && "$RELEASE_TAG" =~ ^[0-9]+\\.[0-9]+\\.[0-9]+$ ]]
test "$(api branches/main .commit.sha)" = "$MAIN_COMMIT"
test "$(api releases/latest '[.tag_name, .draft, .prerelease] | @tsv')" = "$(printf '%s\\tfalse\\tfalse' "$RELEASE_TAG")"
read -r type sha < <(api "git/ref/tags/$RELEASE_TAG" '[.object.type, .object.sha] | @tsv')
if [ "$type" = tag ]; then read -r type sha < <(api "git/tags/$sha" '[.object.type, .object.sha] | @tsv'); fi
test "$type" = commit
test "$sha" = "$RELEASE_COMMIT"
'''
PINS = {
    'actions/checkout': '3d3c42e5aac5ba805825da76410c181273ba90b1',
    'actions/upload-artifact': 'cf430e030ddbb5b0abf93d22962f4752f3646cd9',
    'actions/download-artifact': '9000827ccba6bdab643e8b6fd33ac0654aef8333',
    'actions/upload-pages-artifact': 'fc324d3547104276b827a68afc52ff2a11cc49c9',
    'actions/configure-pages': '45bfe0192ca1faeb007ade9deae92b16b8254a0d',
    'actions/deploy-pages': '368f82528645a54fb793d4d04e342629a3f51346',
    'ruby/setup-ruby': 'd04e0ade5751d863a3a446549819cebffb0a6973',
    'ThorFuchs/github/release-graph': 'cb11f9985284b86d1bbab031e85d08fd8e7da6ad',
}
LINUX_IMAGE = 'swift:6.4.2-noble@sha256:97b9d09f1e922ee794067ea8eec4874083c97d2d5027a6a409e398d82ebca016'
LINUX_TOOLS = '''apt-get update
apt-get install --yes --no-install-recommends python3 ruby
git config --global --add safe.directory "$GITHUB_WORKSPACE"
'''
# Swift-Diagram-Engine shapes text with the system HarfBuzz and FreeType.
DOWNSTREAM_TOOLS = LINUX_TOOLS.replace('python3 ruby', 'python3 ruby pkg-config libharfbuzz-dev libfreetype-dev')
REFERENCE_PREPARATION = '''gem install date --version 3.5.1 --no-document
gem install time --version 0.4.2 --no-document
git init "$LIQUID_REFERENCE_PATH"
git -C "$LIQUID_REFERENCE_PATH" remote add origin https://github.com/Shopify/liquid.git
git -C "$LIQUID_REFERENCE_PATH" fetch --depth 1 origin 8e5f12483b86a01ec763041c7b240588e64c5058
git -C "$LIQUID_REFERENCE_PATH" checkout --detach FETCH_HEAD
'''
SWIFT_TOOLCHAIN = '''curl -fsSL -o "$RUNNER_TEMP/swift.tar.gz" https://download.swift.org/swift-6.4.2-release/ubuntu2404/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE-ubuntu24.04.tar.gz
echo "2e9ebec040ad459dd89a6d093a02d8314939135104850fae4d5c0f174fb3ba8c  $RUNNER_TEMP/swift.tar.gz" | sha256sum --check
mkdir "$RUNNER_TEMP/swift"
tar xzf "$RUNNER_TEMP/swift.tar.gz" -C "$RUNNER_TEMP/swift" --strip-components=1
echo "$RUNNER_TEMP/swift/usr/bin" >> "$GITHUB_PATH"
'''
COMPARISON_PREPARATION = REFERENCE_PREPARATION.replace(
    'git init', 'BUNDLE_GEMFILE="$PWD/Tools/LiquidSpecAdapter/Gemfile" BUNDLE_FROZEN=true bundle install\ngit init', 1) + '''git init "$LIQUID_SPEC_PATH"
git -C "$LIQUID_SPEC_PATH" remote add origin https://github.com/Shopify/liquid-spec.git
git -C "$LIQUID_SPEC_PATH" fetch --depth 1 origin 84bf25e0edbca5f7e530574788b0f875ab331f50
git -C "$LIQUID_SPEC_PATH" checkout --detach FETCH_HEAD
'''
COMPARISON_RUN = ('python3 -B Scripts/compare_with_ruby.py all --spec-path "$LIQUID_SPEC_PATH" --reference-path "$LIQUID_REFERENCE_PATH" '
                  '--machine-label "$MACHINE_LABEL" --gem-path "$RUNNER_TEMP/comparison-gems"')
AGGREGATE_RUN = '''python3 - <<'PY'
import json, os
needs = json.loads(os.environ['NEEDS_JSON'])
if set(needs) != {'qualify', 'docs', 'archive', 'linux', 'reference', 'wasi'} or any(
    needs[name].get('result') != 'success' for name in needs
):
    raise SystemExit('Every required lane and clean archive must succeed')
print('Repository correctness passed')
PY
'''


def load_yaml(text):
    result = subprocess.run(['ruby', '-e', PARSER], input=text, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError('Workflow YAML rejected: ' + result.stderr.strip())
    return json.loads(result.stdout)


def demand(value, message):
    if not value:
        raise RuntimeError(message)


def steps(job, kind):
    demand(isinstance(job.get('steps'), list) and job['steps'] and job['steps'][0] == HOST_GUARD,
           'Hosted-runner admission must precede checkout or execution')
    demand('uses' not in job and job.get('continue-on-error', False) is False,
           'No reusable job or tolerated required failure')
    demand(not any(step.get('continue-on-error', False) is not False for step in job['steps']),
           'No tolerated step failure')
    demand('runner.' not in json.dumps(job.get('env', {})),
           'Runner context must be exported from the first step')
    for step in job['steps']:
        action = step.get('uses')
        if action:
            name, _, pin = action.partition('@')
            demand(PINS.get(name) == pin, 'Actions must retain reviewed repositories and immutable pins')
            if name == 'actions/checkout':
                demand(kind != 'privileged' and step.get('with') == {'persist-credentials': False},
                       'Checkout cannot persist credentials or override the event source')
        demand(not any(key in step for key in ['working-directory', 'shell']),
               'Review changed command execution boundary')


def run_step(job, name, command, condition=None):
    selected = [step for step in job['steps'] if step.get('name') == name]
    demand(len(selected) == 1 and selected[0].get('run') == command
           and selected[0].get('if') == condition, 'Required command/condition changed: ' + name)
    return selected[0]


def manual_inputs(triggers, names):
    demand(isinstance(triggers, dict) and set(triggers) == {'workflow_dispatch'},
           'Controlled workflows must be manual only')
    inputs = (triggers.get('workflow_dispatch') or {}).get('inputs', {})
    demand(set(inputs) == set(names), 'Review changed dispatch inputs')
    for name in names:
        demand(inputs[name].get('required') is True and inputs[name].get('type') == 'string',
               'Explicit required string input missing')


def validate(document, kind='ci'):
    if not isinstance(document, dict):
        raise RuntimeError('Workflow must be a mapping')
    demand(set(document) == {'name', 'on', 'permissions', 'concurrency', 'jobs'},
           'Review workflow-level defaults, environment or execution substitution')
    triggers = document.get('on')
    demand(isinstance(triggers, dict), 'Workflow triggers must be a mapping')
    if document.get('permissions') != {'contents': 'read'}:
        raise RuntimeError('Workflow defaults must be contents: read')
    jobs = document.get('jobs', {})
    membership = {'ci': set(CI_JOBS) | {'correctness'}, 'benchmarks': {'benchmarks'},
                  'documentation': {'admit', 'deploy'}, 'ruby-comparison': {'compare'},
                  'downstream': {'downstream'}, 'release-graph': {'release-graph'},
                  'cli-programs': set(CLI_PROGRAM_RUNNERS)}
    demand(kind in membership and set(jobs) == membership[kind], 'Review changed workflow/job membership')
    for name, job in jobs.items():
        allowed = {'name', 'runs-on', 'timeout-minutes', 'steps'}
        if kind == 'ci':
            allowed |= {'qualify': {'strategy', 'env', 'needs'}, 'archive': {'needs', 'container', 'env'},
                        'docs': {'container', 'env'}, 'linux': {'strategy', 'container', 'env'}, 'reference': {'env'},
                        'wasi': {'container', 'env'}, 'correctness': {'needs', 'if'}}[name]
        elif kind in ['benchmarks', 'ruby-comparison', 'cli-programs']:
            allowed |= {'env'}
            if kind == 'cli-programs' and name == 'macos-arm64':
                allowed.add('needs')
        elif kind == 'downstream':
            allowed |= {'strategy', 'container', 'env'}
        elif kind == 'documentation':
            allowed |= {'if', 'permissions'}
            if name == 'deploy': allowed |= {'needs', 'environment'}
            if name == 'admit': allowed |= {'outputs'}
        demand(set(job) == allowed, 'Review job defaults, environment, container or execution substitution')
        expected_env = {'DEVELOPER_DIR': '/Applications/Xcode_27.2.app/Contents/Developer', 'PYTHONDONTWRITEBYTECODE': '1'}
        if (kind == 'ci' and name in ['archive', 'linux', 'wasi']) or kind == 'downstream': expected_env = {'PYTHONDONTWRITEBYTECODE': '1', 'LIQUID_SWIFTPM_FLAGS': '--jobs 2'}
        if (kind == 'ci' and name in ['docs', 'reference']) or kind == 'ruby-comparison' or (kind == 'cli-programs' and name != 'macos-arm64'): expected_env = {'PYTHONDONTWRITEBYTECODE': '1'}
        if 'env' in allowed: demand(job['env'] == expected_env, 'Review compiler/tool/environment substitution')
        privileged = kind == 'documentation' and name == 'deploy'
        expected_runner = 'xcode-27' if kind == 'benchmarks' or (kind == 'ci' and name not in ['correctness', 'linux', 'wasi']) else 'ubuntu-latest'
        if (kind == 'ci' and name in ['docs', 'archive', 'linux', 'reference', 'wasi']) or kind in ['ruby-comparison', 'downstream', 'release-graph']: expected_runner = 'ubuntu-24.04'
        if kind == 'cli-programs': expected_runner = CLI_PROGRAM_RUNNERS[name][1]
        if job.get('runs-on') != expected_runner:
            raise RuntimeError('Only the reviewed GitHub-hosted image labels are permitted')
        steps(job, 'privileged' if privileged else 'read-only')
        if not privileged:
            allowed = {'contents': 'read', 'actions': 'read'} if kind == 'documentation' else {'contents': 'read'}
            if job.get('permissions', {'contents': 'read'}) != allowed or 'environment' in job:
                raise RuntimeError('Qualification cannot receive publishing permissions/environments')
        else:
            if job.get('permissions') != {'contents': 'read', 'pages': 'write', 'id-token': 'write'}:
                raise RuntimeError('Unexpected publishing permissions')
            if job.get('environment', {}).get('name') != 'github-pages':
                raise RuntimeError('Pages must use its dedicated environment')
    serialized = json.dumps(document)
    for forbidden in ['secrets', 'github.event.pull_request.head', 'workflow_run', 'pull_request_target', 'secrets: inherit']:
        if forbidden in serialized:
            raise RuntimeError('Untrusted content or credentials cross a qualification boundary')
    if kind == 'ci':
        demand(isinstance(triggers, dict) and set(triggers) == {'push', 'pull_request', 'workflow_dispatch'}
               and triggers['push'] == {'branches': ['main']} and triggers['pull_request'] is None
               and triggers['workflow_dispatch'] is None, 'Correctness events must remain complete without path filters')
        q, d, a, l, r, w, c = (jobs[name] for name in CI_JOBS + ['correctness'])
        checkout = {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}}
        tools = {'name': 'Install Linux qualification tools', 'run': LINUX_TOOLS}

        def evidence(name, artifact, path):
            return {'name': name, 'if': 'always()', 'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'],
                    'with': {'name': artifact, 'path': path, 'if-no-files-found': 'error', 'retention-days': 30}}

        # Apple-host lanes on xcode-27.
        demand(q.get('strategy') == {'fail-fast': False, 'matrix': {'lane': MACOS_LANES}}, 'Apple-host lanes changed')
        demand(q.get('name') == 'Swift 6.4 / ${{ matrix.lane }}', 'Apple-host job identity changed')
        demand('if' not in q and q['needs'] == ['linux', 'docs', 'archive', 'reference', 'wasi'],
               'Apple correctness requires all portable checks')
        demand(q['steps'] == [HOST_GUARD, checkout,
            {'name': 'Qualify', 'run': "env LIQUID_SWIFTPM_FLAGS='--jobs 2' python3 -B Scripts/ci.py --lane '${{ matrix.lane }}'"},
            evidence('Retain qualification evidence', 'liquid-${{ matrix.lane }}', 'Artifacts/${{ matrix.lane }}/')],
            'Apple platform qualification steps changed')

        # Keep the admission job and artifact names stable across the host change.
        demand(d['name'] == 'Swift 6.4 / docs' and d['container'] == {'image': LINUX_IMAGE},
               'Documentation job identity or image changed')
        upload = evidence('Retain qualification evidence', 'liquid-docs',
                          'Artifacts/docs/\n!Artifacts/docs/Liquid.doccarchive/**\n!Artifacts/docs/site/**\n')
        upload['with']['include-hidden-files'] = True
        demand(d['steps'] == [HOST_GUARD, checkout, tools,
            {'name': 'Qualify documentation', 'run': 'env -u LIQUID_SWIFTPM_FLAGS python3 -B Scripts/ci.py --lane docs'},
            upload], 'Complete Linux documentation qualification and bounded evidence required')

        # Clean source archive on Linux, consuming this run's documentation.
        demand(a.get('name') == 'Qualify clean source archive' and 'if' not in a and a.get('needs') == 'docs'
               and a.get('container') == {'image': LINUX_IMAGE}, 'Clean archive identity, ordering or image changed')
        downloads = [step for step in a['steps'] if step.get('uses', '').startswith('actions/download-artifact@')]
        demand(len(downloads) == 1 and downloads[0].get('with') == {'name': 'liquid-docs', 'path': 'Artifacts/docs'},
               'Archive must consume its own run documentation')
        demand(a['steps'] == [HOST_GUARD, checkout, tools,
            {'uses': 'actions/download-artifact@' + PINS['actions/download-artifact'], 'with': {'name': 'liquid-docs', 'path': 'Artifacts/docs'}},
            {'run': 'python3 -B Scripts/ci.py --lane archive'},
            evidence('Retain correctness archive assets', 'liquid-archive', 'Artifacts/archive/')],
            'Strict archive has a closed uncached action/command/evidence graph')

        # Portable Swift lanes on Linux.
        demand(l.get('name') == 'Swift 6.4 / Linux ${{ matrix.lane }}' and 'if' not in l and 'needs' not in l
               and l.get('container') == {'image': LINUX_IMAGE}, 'Linux job identity, ordering or digest-pinned image changed')
        demand(l.get('strategy') == {'fail-fast': False, 'matrix': {'lane': LINUX_LANES}}, 'All Linux correctness lanes required')
        demand(l['steps'] == [HOST_GUARD, checkout, tools,
            {'name': 'Qualify Linux lane', 'run': "python3 -B Scripts/ci.py --lane '${{ matrix.lane }}'"},
            evidence('Retain Linux qualification evidence', 'liquid-linux-${{ matrix.lane }}', 'Artifacts/${{ matrix.lane }}/')],
            'Linux lanes have a closed uncached action/command/evidence graph')

        # Pinned Ruby reference on a plain hosted Linux image (Ruby only, no Swift toolchain).
        demand(r.get('name') == 'Swift 6.4 / reference' and 'if' not in r and 'needs' not in r and 'container' not in r,
               'Reference job identity or ordering changed')
        reference_env = {'LIQUID_REFERENCE_PATH': '${{ runner.temp }}/shopify-liquid'}
        demand(r['steps'] == [HOST_GUARD, checkout,
            {'name': 'Set up pinned Ruby reference runtime', 'uses': 'ruby/setup-ruby@' + PINS['ruby/setup-ruby'],
             'with': {'ruby-version': '4.0.1'}},
            {'name': 'Prepare pinned reference', 'env': reference_env, 'run': REFERENCE_PREPARATION},
            {'name': 'Qualify reference behavior', 'env': reference_env,
             'run': 'python3 -B Scripts/ci.py --lane reference --reference-path "$LIQUID_REFERENCE_PATH"'},
            evidence('Retain reference evidence', 'liquid-reference', 'Artifacts/reference/')],
            'Reference pin/runtime acquisition or evidence changed')

        # WASI.
        demand(w.get('name') == 'Swift 6.4 / WASI' and 'if' not in w and 'needs' not in w
               and w.get('container') == {'image': LINUX_IMAGE}, 'WASI job identity, ordering or digest-pinned image changed')
        demand(w['steps'] == [HOST_GUARD, checkout, tools,
            {'name': 'Qualify WASI', 'run': 'python3 -B Scripts/ci.py --lane wasi'},
            evidence('Retain WASI qualification evidence', 'liquid-wasi', 'Artifacts/wasi/')],
            'WASI has a closed uncached action/command/evidence graph')

        # Fail-closed aggregate.
        demand(c.get('name') == 'Repository correctness' and c.get('if') == 'always()'
               and c.get('needs') == CI_JOBS and len(c['steps']) == 2,
               'Fail-closed always-run aggregate required')
        step = run_step(c, 'Admit every required result', AGGREGATE_RUN)
        demand(step.get('env') == {'NEEDS_JSON': '${{ toJSON(needs) }}'}, 'Aggregate must use actual dependency results')
        demand(set(c['steps'][1]) == {'name', 'env', 'run'}, 'Aggregate execution boundary changed')
        demand(document['concurrency'] == {
            'group': "${{ github.workflow }}-${{ github.event_name }}-${{ (github.event_name == 'push' || github.event_name == 'pull_request') && github.ref || github.run_id }}",
            'cancel-in-progress': "${{ github.event_name == 'pull_request' }}"},
            'Correctness cancellation policy changed')
        demand(not any(word in serialized for word in ['performance', 'deploy-pages', 'configure-pages', 'upload-pages-artifact', 'github.token']),
               'Routine correctness cannot run timing, publish or receive an API token')
    elif kind == 'benchmarks':
        inputs = (triggers or {}).get('workflow_dispatch', {}).get('inputs', {})
        strings = {name: value for name, value in inputs.items() if name != 'confirmation'}
        manual_inputs({'workflow_dispatch': {'inputs': strings}}, ['source_commit', 'commission_record'])
        demand(set(triggers) == {'workflow_dispatch'} and set(inputs) == {'source_commit', 'commission_record', 'confirmation'}
               and inputs['confirmation'] == {'description': 'Dispatch does not itself approve timing or performance',
                   'required': True, 'type': 'choice', 'default': 'Not commissioned',
                   'options': ['Not commissioned', 'Separate timing commission approved']}, 'Explicit timing confirmation required')
        b = jobs['benchmarks']
        demand('if' not in b and 'needs' not in b and len(b['steps']) == 7, 'Review controlled benchmark graph')
        bind = next((step for step in b['steps'] if step.get('name') == 'Bind commissioned source'), {})
        demand(bind.get('env') == {'SOURCE_COMMIT': '${{ inputs.source_commit }}',
                'COMMISSION_RECORD': '${{ inputs.commission_record }}', 'CONFIRMATION': '${{ inputs.confirmation }}'},
               'Bind dispatch data through environment, never shell interpolation')
        run_step(b, 'Bind commissioned source', 'python3 -B Scripts/benchmark_request.py')
        run_step(b, 'Prepare immutable baseline', 'git fetch --no-tags --depth 1 origin 9963591f18ef8aa1d1a8d9cd9bcc5508c82b5d4e')
        run_step(b, 'Measure candidate', 'env -u LIQUID_SWIFTPM_FLAGS python3 -B Scripts/ci.py --lane performance')
        run_step(b, 'Measure matched comparison', 'env -u LIQUID_SWIFTPM_FLAGS python3 -B Scripts/ci.py --lane matched-performance')
        names = [step.get('name') for step in b['steps']]
        demand(names.index('Bind commissioned source') < names.index('Prepare immutable baseline') < names.index('Measure candidate') < names.index('Measure matched comparison'),
               'Benchmark admission and launches must remain serial')
        demand(document.get('concurrency') == {'group': 'liquid-controlled-benchmarks', 'cancel-in-progress': False},
               'Do not overlap or cancel controlled measurements')
        demand(b['steps'][1] == {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}}
               and set(bind) == {'name', 'env', 'run'}, 'Controlled source checkout/binding changed')
        for index in [3, 4, 5]: demand(set(b['steps'][index]) == {'name', 'run'}, 'Measurement step substitution')
        demand(b['steps'][-1] == {'name': 'Retain every measurement', 'if': 'always()',
            'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'], 'with': {
                'name': 'liquid-controlled-benchmarks', 'path': 'Artifacts/benchmark-request.json\nArtifacts/performance/\nArtifacts/matched-performance/\n',
                'if-no-files-found': 'error', 'retention-days': 30}}, 'Complete measurement preservation required')
    elif kind == 'downstream':
        # Consumer builds on Linux; they report breaks and never gate Repository correctness.
        demand(set(triggers) == {'push', 'pull_request', 'workflow_dispatch'}
               and triggers['push'] == {'branches': ['main'], 'paths': DOWNSTREAM_PATHS}
               and triggers['pull_request'] == {'paths': DOWNSTREAM_PATHS} and triggers['workflow_dispatch'] is None,
               'Downstream triggers changed')
        j = jobs['downstream']
        demand(j.get('name') == 'Downstream / ${{ matrix.package }}' and 'if' not in j and 'needs' not in j
               and j.get('container') == {'image': LINUX_IMAGE}, 'Downstream job identity, ordering or image changed')
        demand(j.get('strategy') == {'fail-fast': False, 'matrix': {'package': DOWNSTREAM_PACKAGES}},
               'Every known downstream package required')
        demand(j['steps'] == [HOST_GUARD,
            {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}},
            {'name': 'Install Linux qualification tools', 'run': DOWNSTREAM_TOOLS},
            {'name': 'Build and test the downstream package', 'run': "python3 -B Scripts/check_downstream.py '${{ matrix.package }}'"},
            {'name': 'Retain downstream evidence', 'if': 'always()', 'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'],
             'with': {'name': 'liquid-downstream-${{ matrix.package }}', 'path': 'Artifacts/downstream-${{ matrix.package }}/',
                      'if-no-files-found': 'error', 'retention-days': 30}}],
            'Downstream has a closed uncached action/command/evidence graph')
        demand(document['concurrency'] == {'group': 'liquid-${{ github.workflow }}-${{ github.ref }}', 'cancel-in-progress': True},
               'Downstream cancellation policy changed')
        demand(not any(word in serialized for word in ['deploy-pages', 'github.token']), 'Downstream cannot publish or receive an API token')
    elif kind == 'release-graph':
        # Compares the manifest with the newest public tags; it never gates Repository correctness.
        demand(set(triggers) == {'pull_request', 'workflow_dispatch'}
               and triggers['pull_request'] == {'paths': RELEASE_GRAPH_PATHS} and triggers['workflow_dispatch'] is None,
               'Release graph triggers changed')
        j = jobs['release-graph']
        demand(j.get('name') == 'Newest platform releases fit', 'Release graph job identity changed')
        demand(j['steps'] == [HOST_GUARD,
            {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}},
            {'uses': 'ThorFuchs/github/release-graph@' + PINS['ThorFuchs/github/release-graph']}],
            'Release graph runs one pinned action and nothing else')
        demand(document['concurrency'] == {'group': 'liquid-${{ github.workflow }}-${{ github.ref }}', 'cancel-in-progress': True},
               'Release graph cancellation policy changed')
        demand('github.token' not in serialized, 'Release graph cannot receive an API token')
    elif kind == 'cli-programs':
        # Builds with the default read-only token; publishing stays a maintainer action.
        demand(set(triggers) == {'pull_request', 'workflow_dispatch'}
               and triggers['pull_request'] == {'paths': CLI_PROGRAM_PATHS} and triggers['workflow_dispatch'] is None,
               'CLI program triggers changed')
        demand(jobs['macos-arm64']['needs'] == ['linux-x86-64', 'linux-arm64'],
               'The Mac program requires both Linux programs')
        for name, (system, _) in CLI_PROGRAM_RUNNERS.items():
            j = jobs[name]
            demand(j.get('name') == 'Program / ' + system, 'CLI program job identity changed')
            work = [{'name': 'Build and pack', 'run': 'python3 -B Scripts/package_cli.py'},
                    {'name': 'Install into an empty directory', 'run': CLI_PROGRAM_INSTALL_MACOS}] if name == 'macos-arm64' else [
                    {'name': 'Build and pack', 'run': CLI_PROGRAM_BUILD},
                    {'name': 'Install on Ubuntu 22.04, Debian 12 and AlmaLinux 9', 'run': CLI_PROGRAM_INSTALL}]
            demand(j['steps'] == [HOST_GUARD,
                {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}}, *work,
                {'name': 'Retain the program', 'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'],
                 'with': {'name': 'liquid-program-' + system, 'path': 'Artifacts/cli-programs/',
                          'if-no-files-found': 'error', 'retention-days': 30}}],
                'CLI programs have a closed uncached action/command/image/evidence graph')
        demand(document['concurrency'] == {
            'group': "${{ github.workflow }}-${{ github.event_name }}-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}",
            'cancel-in-progress': "${{ github.event_name == 'pull_request' }}"},
            'CLI program cancellation policy changed')
        demand('github.token' not in serialized, 'CLI programs cannot receive an API token')
    elif kind == 'ruby-comparison':
        # Manual, read-only comparison on one hosted Linux VM; it never gates correctness.
        manual_inputs(triggers, ['machine_label'])
        j = jobs['compare']
        demand(j.get('name') == 'Same-machine comparison with Ruby Liquid' and 'if' not in j and 'needs' not in j
               and 'container' not in j, 'Comparison job identity or ordering changed')
        references = {'LIQUID_REFERENCE_PATH': '${{ runner.temp }}/shopify-liquid', 'LIQUID_SPEC_PATH': '${{ runner.temp }}/liquid-spec'}
        demand(j['steps'] == [HOST_GUARD,
            {'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}},
            {'name': 'Set up pinned Ruby runtime', 'uses': 'ruby/setup-ruby@' + PINS['ruby/setup-ruby'], 'with': {'ruby-version': '4.0.1'}},
            {'name': 'Install pinned Swift toolchain', 'run': SWIFT_TOOLCHAIN},
            {'name': 'Prepare pinned references', 'env': references, 'run': COMPARISON_PREPARATION},
            {'name': 'Compare with Ruby Liquid', 'env': dict(references, MACHINE_LABEL='${{ inputs.machine_label }}'), 'run': COMPARISON_RUN},
            {'name': 'Retain comparison evidence', 'if': 'always()', 'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'],
             'with': {'name': 'liquid-ruby-comparison', 'path': 'Artifacts/ruby-comparison/\nArtifacts/liquid-spec-reviewed/\nArtifacts/reference/\n',
                      'if-no-files-found': 'error', 'retention-days': 90}}],
            'Comparison pins, toolchain digest, commands or evidence changed')
        demand(document.get('concurrency') == {'group': 'liquid-ruby-comparison', 'cancel-in-progress': False},
               'Do not overlap or cancel comparison runs')
    else:
        manual_inputs(triggers, ['correctness_run_id', 'correctness_run_attempt', 'main_commit', 'release_tag', 'approval_record'])
        admit, deploy = jobs['admit'], jobs['deploy']
        demand(admit.get('if') == MAIN_DISPATCH and deploy.get('if') == MAIN_DISPATCH
               and 'needs' not in admit and deploy.get('needs') == 'admit', 'Pages requires explicit admitted main dispatch')
        demand(len(admit['steps']) == 5 and len(deploy['steps']) == 4, 'Review documentation admission/deployment graph')
        step = run_step(admit, 'Verify run, release, source and artifact', 'python3 -B Scripts/documentation_admission.py --run-id "$CORRECTNESS_RUN_ID" --run-attempt "$CORRECTNESS_RUN_ATTEMPT" --commit "$MAIN_COMMIT" --release-tag "$RELEASE_TAG" --approval-record "$APPROVAL_RECORD" --output "$RUNNER_TEMP/liquid-docs-admission"')
        demand(step.get('env') == {'GH_TOKEN': '${{ github.token }}', 'CORRECTNESS_RUN_ID': '${{ inputs.correctness_run_id }}',
               'CORRECTNESS_RUN_ATTEMPT': '${{ inputs.correctness_run_attempt }}', 'MAIN_COMMIT': '${{ inputs.main_commit }}',
               'RELEASE_TAG': '${{ inputs.release_tag }}', 'APPROVAL_RECORD': '${{ inputs.approval_record }}'}, 'Unbound documentation request')
        demand(admit.get('outputs') == {'release_commit': '${{ steps.admission.outputs.release_commit }}'},
               'Admission may only hand the verified release commit to deployment')
        demand(set(step) == {'name', 'id', 'env', 'run'} and step['id'] == 'admission' and admit['steps'][1] == {
            'uses': 'actions/checkout@' + PINS['actions/checkout'], 'with': {'persist-credentials': False}}, 'Read-only admission source changed')
        demand(admit['steps'][3] == {'name': 'Retain admission evidence', 'if': 'always()',
            'uses': 'actions/upload-artifact@' + PINS['actions/upload-artifact'], 'with': {
                'name': 'liquid-documentation-admission', 'path': '${{ runner.temp }}/liquid-docs-admission/admission.json',
                'if-no-files-found': 'error', 'retention-days': 30}}, 'Complete admission preservation required')
        demand(deploy['steps'][1] == {'name': 'Recheck admitted revisions', 'env': {
                   'GH_TOKEN': '${{ github.token }}', 'MAIN_COMMIT': '${{ inputs.main_commit }}',
                   'RELEASE_TAG': '${{ inputs.release_tag }}', 'RELEASE_COMMIT': '${{ needs.admit.outputs.release_commit }}'},
                   'run': PAGES_RECHECK}, 'Deployment must recheck main and the release tag, and run nothing else')
        demand([step.get('uses') for step in deploy['steps'][2:]] == ['actions/configure-pages@' + PINS['actions/configure-pages'], 'actions/deploy-pages@' + PINS['actions/deploy-pages']],
               'Privileged Pages job may only configure/deploy; no checkout or source/artifact execution')
        demand(deploy['steps'][2] == {'uses': 'actions/configure-pages@' + PINS['actions/configure-pages']}
               and deploy['steps'][3] == {'id': 'deployment', 'uses': 'actions/deploy-pages@' + PINS['actions/deploy-pages']},
               'No alternate privileged artifact, ref, token or command')
        pages = admit['steps'][-1]
        demand(pages.get('uses') == 'actions/upload-pages-artifact@' + PINS['actions/upload-pages-artifact']
               and pages.get('with') == {'path': '${{ runner.temp }}/liquid-docs-admission/site', 'include-hidden-files': True}
               and 'if' not in pages, 'Only successful admitted site can become Pages artifact')
        demand(set(pages) == {'name', 'uses', 'with'} and deploy['environment'] == {
            'name': 'github-pages', 'url': '${{ steps.deployment.outputs.page_url }}'}, 'Pages execution boundary changed')
        demand(document['concurrency'] == {'group': 'github-pages', 'cancel-in-progress': False}, 'Pages publication must remain serial')
    return {'schemaVersion': 2, 'kind': kind, 'jobs': len(jobs), 'runnerLabels': sorted({job['runs-on'] for job in jobs.values()}, reverse=True),
            'forkApprovalIsSandbox': False, 'sharedCaches': False, 'routineTiming': False, 'routineDeployment': False}


def audit(path):
    root = Path(path).parent
    expected = {'ci.yml': 'ci', 'benchmarks.yml': 'benchmarks', 'documentation.yml': 'documentation',
                'ruby-comparison.yml': 'ruby-comparison', 'downstream.yml': 'downstream',
                'release-graph.yml': 'release-graph', 'cli-programs.yml': 'cli-programs'}
    demand({p.name for p in root.iterdir() if p.is_file()} == set(expected), 'Review the complete workflow closure')
    demand(not any(p.is_symlink() or not p.is_file() for p in root.iterdir()), 'Only declared regular workflow files permitted')
    return {name: validate(load_yaml((root / name).read_text()), kind) for name, kind in expected.items()}
