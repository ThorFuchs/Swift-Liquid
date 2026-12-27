#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Admit the stable release site of an exact successful main run before a separate Pages job.

The site is the `liquid-linux-release-docs` artifact: the documentation of the
latest published stable release (its tag's commit and tree), built by the site
tooling of the qualified main commit. Both revisions are verified independently:
the tooling against the run, its receipt and main; the release against GitHub's
latest release, the tag and its commit tree. The development site `liquid-docs`
stays a preview and archive input and is never admitted.

The read-only admission job runs reviewed main tooling. The privileged deploy job
never checks out source or executes artifact contents. Importing this module is
pure; tests use offline metadata and ZIP bodies, never the API or a deployment.
"""
import argparse
import datetime
import io
import json
import os
from pathlib import Path
import re
import stat
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from documentation_transport import (ARCHIVE, DESCRIPTOR, admit_site, write_site,
                                     require, digest, strict_json, safe_path)
import documentation_corrections

REPOSITORY = 'ThorFuchs/Swift-Liquid'
REPOSITORY_ID = 1419107517
# Mirrors the correctness jobs in .github/workflows/ci.yml (see workflow_policy.py).
CHECKS = ({'Swift 6.4 / ' + lane for lane in ['docs', 'platforms', 'reference', 'WASI']}
          | {'Swift 6.4 / Linux ' + lane for lane in ['native', 'safety', 'installation', 'swift-json-2', 'api', 'jekyll', 'macros', 'release-docs']}
          | {'Qualify clean source archive', 'Repository correctness'})
ARTIFACT = 'liquid-linux-release-docs'
SITE_JOB = 'Swift 6.4 / Linux release-docs'
LANE = 'release-docs'
STABLE = re.compile(r'^(\d+)\.(\d+)\.(\d+)$')
SHA = re.compile('[0-9a-f]{40}')
MAX_ZIP = 64 * 1024 * 1024
MAX_EXPANDED = 256 * 1024 * 1024


def validate_run(repository, run, workflow, jobs, commit, context, main, attempt=None):
    require(re.fullmatch('[0-9a-f]{40}', commit), 'Full source commit required')
    require(context.get('GITHUB_REPOSITORY') == REPOSITORY
            and context.get('GITHUB_EVENT_NAME') == 'workflow_dispatch'
            and context.get('GITHUB_REF') == 'refs/heads/main'
            and context.get('GITHUB_SHA') == commit, 'Only exact main dispatch is admitted')
    require(repository.get('id') == REPOSITORY_ID and repository.get('full_name') == REPOSITORY,
            'Wrong repository identity')
    require(type(run.get('id')) is int and run['id'] > 0
            and type(run.get('run_attempt')) is int and run['run_attempt'] > 0
            and type(workflow.get('id')) is int and workflow['id'] > 0, 'Explicit run/attempt/workflow identities required')
    require(run.get('repository', {}).get('id') == REPOSITORY_ID
            and run.get('head_repository', {}).get('id') == REPOSITORY_ID,
            'Foreign run source is forbidden')
    require(run.get('event') == 'push' and run.get('head_branch') == 'main'
            and run.get('head_sha') == commit and run.get('path') == '.github/workflows/ci.yml'
            and run.get('workflow_id') == workflow.get('id')
            and workflow.get('path') == '.github/workflows/ci.yml', 'Wrong correctness run source or workflow')
    require(attempt is None or run['run_attempt'] == attempt, 'Run attempt differs from the approved attempt')
    require(run.get('status') == 'completed' and run.get('conclusion') == 'success',
            'Correctness run did not succeed')
    require(main.get('commit', {}).get('sha') == commit, 'Main moved; dispatch must be reconsidered')
    names = [job.get('name') for job in jobs]
    require(len(names) == len(CHECKS) and set(names) == CHECKS, 'Missing, duplicate or unexpected required job')
    for job in jobs:
        require(job.get('run_id') == run['id'] and job.get('head_sha') == commit
                and job.get('status') == 'completed' and job.get('conclusion') == 'success',
                'Every exact-source correctness job must succeed')


def validate_run_stable(before, after):
    keys = ['id', 'run_attempt', 'status', 'conclusion', 'head_sha', 'event', 'head_branch', 'workflow_id', 'path']
    require(all(before.get(key) == after.get(key) for key in keys),
            'Correctness run/attempt changed during admission')


def utc_timestamp(value):
    require(isinstance(value, str) and re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z', value),
            'Literal UTC artifact/job timestamp required')
    return datetime.datetime.fromisoformat(value.replace('Z', '+00:00'))


def validate_artifact(metadata, run, docs_job):
    origin = metadata.get('workflow_run', {})
    require(metadata.get('name') == ARTIFACT and metadata.get('expired') is False
            and type(metadata.get('id')) is int and metadata['id'] > 0,
            'Wrong, absent or expired documentation artifact')
    require(origin.get('id') == run['id'] and origin.get('repository_id') == REPOSITORY_ID
            and origin.get('head_repository_id') == REPOSITORY_ID
            and origin.get('head_branch') == 'main' and origin.get('head_sha') == run['head_sha'],
            'Artifact origin does not match the admitted main run')
    require(isinstance(metadata.get('digest'), str)
            and re.fullmatch('sha256:[0-9a-f]{64}', metadata['digest']), 'Artifact digest required')
    require(type(metadata.get('size_in_bytes')) is int and 0 < metadata['size_in_bytes'] <= MAX_ZIP,
            'Artifact download size outside admitted bound')
    require(docs_job.get('name') == SITE_JOB and docs_job.get('run_id') == run['id']
            and docs_job.get('head_sha') == run['head_sha'] and docs_job.get('conclusion') == 'success',
            'Latest-attempt release documentation job required')
    started, completed = (utc_timestamp(docs_job.get(key)) for key in ['started_at', 'completed_at'])
    created, updated = (utc_timestamp(metadata.get(key)) for key in ['created_at', 'updated_at'])
    require(started <= created <= updated <= completed,
            'Artifact was not created/finalized inside admitted latest-attempt documentation job')


def validate_release(tag, latest, releases, ref, tag_object, commit):
    """The approved tag is GitHub's latest stable release; returns its exact commit and tree.

    `tag_object` is the annotated tag (None for a lightweight tag). A matching version
    string is not enough: the tag must resolve to `commit`, whose tree is recorded.
    """
    require(isinstance(tag, str) and STABLE.match(tag), 'Stable release tag (MAJOR.MINOR.PATCH) required')
    require(latest.get('tag_name') == tag and latest.get('draft') is False and latest.get('prerelease') is False
            and type(latest.get('id')) is int and isinstance(latest.get('published_at'), str),
            'Approved tag is not the latest published stable release')
    require(isinstance(releases, list) and len(releases) < 100, 'Unexpected release listing')
    published = [row.get('tag_name') for row in releases if row.get('draft') is False and row.get('prerelease') is False
                 and isinstance(row.get('tag_name'), str) and STABLE.match(row['tag_name'])]
    require(tag in published and max(published, key=lambda t: tuple(map(int, t.split('.')))) == tag,
            'A newer stable release exists than the approved tag')
    target = ref.get('object', {})
    require(ref.get('ref') == 'refs/tags/' + tag and target.get('type') in ['tag', 'commit']
            and isinstance(target.get('sha'), str) and SHA.fullmatch(target['sha']), 'Release tag reference not found')
    if target['type'] == 'tag':
        require(tag_object is not None and tag_object.get('sha') == target['sha'] and tag_object.get('tag') == tag
                and tag_object.get('object', {}).get('type') == 'commit', 'Annotated release tag does not name a commit')
        sha = tag_object['object'].get('sha')
    else:
        require(tag_object is None, 'Unexpected annotated tag object')
        sha = target['sha']
    require(isinstance(sha, str) and SHA.fullmatch(sha) and commit.get('sha') == sha
            and isinstance(commit.get('tree', {}).get('sha'), str) and SHA.fullmatch(commit['tree']['sha']),
            'Release tag commit or tree is unavailable')
    return {'tag': tag, 'commit': sha, 'tree': commit['tree']['sha'], 'releaseID': latest['id'],
            'publishedAt': latest['published_at'], 'tagObject': target['sha'] if target['type'] == 'tag' else None}


def validate_release_stable(before, after):
    require(before == after, 'Release, tag or tag commit changed during admission')


def admit_zip(body, metadata, run, tree, docs_job, release, corrections):
    validate_artifact(metadata, run, docs_job)
    require(len(body) == metadata['size_in_bytes'] and 'sha256:' + digest(body) == metadata['digest'],
            'Downloaded artifact digest/size mismatch')
    files = {}
    with zipfile.ZipFile(io.BytesIO(body)) as archive:
        infos = archive.infolist()
        require(len(infos) <= 20000 and sum(item.file_size for item in infos) <= MAX_EXPANDED,
                'Expanded artifact outside admitted bound')
        names = set()
        for item in infos:
            name = safe_path(item.filename[:-1] if item.is_dir() else item.filename)
            require(name.casefold() not in names, 'Duplicate or case-ambiguous artifact path')
            names.add(name.casefold())
            mode = item.external_attr >> 16
            require(not stat.S_ISLNK(mode) and (stat.S_IFMT(mode) in [0, stat.S_IFREG, stat.S_IFDIR]),
                    'Links or special files in artifact')
            if not item.is_dir():
                files[name] = archive.read(item)
    require({'receipt.json', 'site.json', ARCHIVE, DESCRIPTOR} <= set(files), 'Documentation transport metadata missing')
    require(not any(name == 'site' or name.startswith('site/') or name.startswith('Liquid.doccarchive/')
                    for name in files), 'Raw DocC/site trees must not enter the ZIP transport')
    receipt, site = strict_json(files['receipt.json']), strict_json(files['site.json'])
    revision = {'commit': run['head_sha'], 'tree': tree, 'clean': True}
    require(receipt.get('lane') == LANE and receipt.get('status') == 'passed'
            and receipt.get('sourceQualified') is True and receipt.get('sourceUnchanged') is True
            and receipt.get('sourceRevision') == revision and receipt.get('endingSourceRevision') == revision,
            'Release documentation receipt is not bound to exact clean main tooling')
    sources = receipt.get('sources', [])
    require(sources and len({row['path'] for row in sources}) == len(sources), 'Invalid source inventory')
    for row in sources:
        safe_path(row['path'])
        require(re.fullmatch('[0-9a-f]{64}', row['sha256']), 'Invalid source digest')
    info = site.get('buildInformation', {})
    require(site.get('status') == 'passed' and site.get('basePath') == '/Swift-Liquid'
            and info.get('toolingCommit') == run['head_sha'] and info.get('toolingTree') == tree
            and info.get('toolingState') == 'clean'
            and info.get('runURL') == 'https://github.com/' + REPOSITORY + '/actions/runs/' + str(run['id'])
            and info.get('toolingInventorySHA256') == digest(json.dumps(sources, sort_keys=True).encode()),
            'Site tooling provenance differs from the qualified main run/source inventory')
    require(info.get('documentationTracks') == 'release' and info.get('sourceState') == 'clean'
            and info.get('releaseTag') == release['tag'] and info.get('packageVersion') == release['tag']
            and info.get('sourceCommit') == release['commit'] and info.get('sourceTree') == release['tree']
            and 'sourceInventorySHA256' not in info,
            'Site does not document the clean source of the latest stable release')
    require(info.get('documentationCorrections') == corrections, 'Documentation corrections differ from the reviewed list')
    actual = admit_site(files[ARCHIVE], strict_json(files[DESCRIPTOR]), files['site.json'])
    require(sum(len(data) for name, data in files.items() if name != ARCHIVE)
            + sum(len(data) for data in actual.files.values()) <= MAX_EXPANDED, 'Combined expanded artifact exceeds bound')
    require({'index.html', 'build-info.json', '.nojekyll', documentation_corrections.QUICK_START} <= set(actual.files),
            'Required site bodies missing')
    require(strict_json(actual.files['build-info.json']) == info, 'Embedded site provenance mismatch')
    page = actual.files['index.html'].decode('utf-8', 'replace')
    require(f'<meta name="swift-liquid-docs:version" content="{release["tag"]}">' in page
            and f'<meta name="swift-liquid-docs:commit" content="{release["commit"]}">' in page
            and '<meta name="swift-liquid-docs:tracks" content="release">' in page
            and 'class="preview-banner"' not in page, 'Landing page does not label the admitted release')
    documentation_corrections.verify_quick_start(actual.files[documentation_corrections.QUICK_START], release['tag'])
    return actual


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, newurl):
        return None


class GitHub:
    def __init__(self, token):
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect)

    def request(self, route, limit=10 * 1024 * 1024):
        require(route == '/repos/' + REPOSITORY or route.startswith('/repos/' + REPOSITORY + '/'),
                'Unexpected API route')
        request = urllib.request.Request('https://api.github.com' + route, headers={
            'Authorization': 'Bearer ' + self.token, 'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28'})
        with self.opener.open(request, timeout=60) as response:
            body = response.read(limit + 1)
        require(len(body) <= limit, 'API response exceeds bound')
        return body

    def json(self, route):
        return strict_json(self.request(route))

    def download(self, artifact_id):
        try:
            self.request('/repos/' + REPOSITORY + '/actions/artifacts/' + str(artifact_id) + '/zip')
        except urllib.error.HTTPError as error:
            require(error.code == 302, 'Artifact download did not provide an admitted redirect')
            location = error.headers.get('Location', '')
            error.close()
            parsed = urllib.parse.urlparse(location)
            require(parsed.scheme == 'https' and parsed.hostname and not parsed.username and not parsed.password
                    and parsed.hostname.endswith(('.blob.core.windows.net', '.actions.githubusercontent.com', '.githubusercontent.com')),
                    'Untrusted artifact download host')
            # The signed storage request receives no GitHub Authorization header.
            with self.opener.open(urllib.request.Request(location), timeout=60) as response:
                body = response.read(MAX_ZIP + 1)
            require(len(body) <= MAX_ZIP, 'Artifact download exceeds bound')
            return body
        raise ValueError('Expected one signed artifact storage redirect')

    def pages(self, route, key):
        rows = []
        for page in range(1, 11):
            data = self.json(route + '?per_page=100&page=' + str(page))
            rows += data[key]
            if len(rows) == data['total_count']:
                return rows
            require(len(rows) < data['total_count'] and data[key], 'Inconsistent API pagination')
        raise ValueError('API pagination exceeds admitted bound')


def fetch_release(api, base, tag):
    """GitHub's latest release, the release list, the tag reference, its tag object and commit."""
    latest = api.json(base + '/releases/latest')
    releases = api.json(base + '/releases?per_page=100&page=1')
    ref = api.json(base + '/git/ref/tags/' + urllib.parse.quote(tag, safe=''))
    target = ref.get('object', {})
    require(isinstance(target.get('sha'), str) and SHA.fullmatch(target['sha']), 'Release tag reference not found')
    tag_object = api.json(base + '/git/tags/' + target['sha']) if target.get('type') == 'tag' else None
    sha = tag_object.get('object', {}).get('sha') if tag_object else target['sha']
    require(isinstance(sha, str) and SHA.fullmatch(sha), 'Release tag does not name a commit')
    commit = api.json(base + '/git/commits/' + sha)
    return validate_release(tag, latest, releases, ref, tag_object, commit)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run-id', required=True)
    parser.add_argument('--run-attempt', required=True)
    parser.add_argument('--commit', required=True)
    parser.add_argument('--release-tag', required=True)
    parser.add_argument('--approval-record', required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    require(re.fullmatch('[1-9][0-9]*', args.run_id), 'Numeric correctness run ID required')
    require(re.fullmatch('[1-9][0-9]*', args.run_attempt), 'Numeric correctness run attempt required')
    require(re.fullmatch('[0-9a-f]{40}', args.commit), 'Full source commit required')
    require(STABLE.match(args.release_tag), 'Stable release tag required')
    require(args.approval_record.strip(), 'Explicit deployment approval record required')
    args.output.mkdir(parents=True, exist_ok=False)
    record = {'status': 'failed', 'sourceCommit': args.commit, 'toolingCommit': args.commit,
              'correctnessRunID': int(args.run_id), 'correctnessRunAttempt': int(args.run_attempt),
              'releaseTag': args.release_tag, 'approvalRecord': args.approval_record,
              'authorityLimit': 'Metadata admission does not grant or independently verify human approval'}
    try:
        api = GitHub(os.environ['GH_TOKEN'])
        base = '/repos/' + REPOSITORY
        repository = api.json(base)
        run = api.json(base + '/actions/runs/' + args.run_id)
        require(run.get('id') == int(args.run_id), 'Wrong run ID')
        workflow = api.json(base + '/actions/workflows/ci.yml')
        attempt = int(args.run_attempt)
        require(run.get('run_attempt') == attempt, 'Run attempt differs from the approved attempt')
        jobs = api.pages(base + '/actions/runs/' + args.run_id + '/attempts/' + str(attempt) + '/jobs', 'jobs')
        main = api.json(base + '/branches/main')
        validate_run(repository, run, workflow, jobs, args.commit, os.environ, main, attempt)
        release = fetch_release(api, base, args.release_tag)
        corrections = documentation_corrections.expected(
            documentation_corrections.load(Path(__file__).resolve().parent.parent), release['tag'])
        site_job = next(job for job in jobs if job['name'] == SITE_JOB)
        artifacts = api.pages(base + '/actions/runs/' + args.run_id + '/artifacts', 'artifacts')
        selected = [row for row in artifacts if row.get('name') == ARTIFACT]
        require(len(selected) == 1, 'Exactly one qualified release documentation artifact required')
        metadata = selected[0]
        validate_artifact(metadata, run, site_job)
        tree = main['commit']['commit']['tree']['sha']
        site = admit_zip(api.download(metadata['id']), metadata, run, tree, site_job, release, corrections)
        # Fresh observations immediately before the site becomes the Pages artifact.
        ending_run = api.json(base + '/actions/runs/' + args.run_id)
        validate_run_stable(run, ending_run)
        require(api.json(base + '/branches/main')['commit']['sha'] == args.commit, 'Main moved during admission')
        ending_release = fetch_release(api, base, args.release_tag)
        validate_release_stable(release, ending_release)
        target = args.output / 'site'
        write_site(site, target)
        record.update(status='passed', repository=repository['full_name'], run=run, endingRun=ending_run,
                      requiredJobs=jobs, artifact=metadata, sourceTree=tree, toolingTree=tree,
                      release=release, documentationCorrections=corrections,
                      siteFiles=[{'path': name, 'sha256': digest(body), 'mode': site.modes[name]}
                                 for name, body in sorted(site.files.items())],
                      limitation='Fresh sequential main and release observations are not a lock; the deploy job '
                                 'rechecks main and the release tag before publishing; no source or artifact code executed')
        outputs = os.environ.get('GITHUB_OUTPUT')
        if outputs:
            with open(outputs, 'a') as handle:
                handle.write('release_commit=' + release['commit'] + '\n')
    except (ValueError, KeyError, TypeError, OSError, StopIteration, zipfile.BadZipFile) as error:
        record['error'] = str(error)
    (args.output / 'admission.json').write_text(json.dumps(record, indent=2) + '\n')
    return 0 if record['status'] == 'passed' else 1


if __name__ == '__main__':
    raise SystemExit(main())
