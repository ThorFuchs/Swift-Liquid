#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# The split between site tooling and documented source follows Swift Math Engine's
# Scripts/Docs/site.sh (Apache-2.0, Copyright 2026 Thor Fuchs).
"""Build the documentation site of a published stable release as a checked preview.

The documented package (DocC catalog, symbol graph, version, CLI and the engine
that runs the gallery) comes from the release tag's commit, checked out in a
separate worktree. The page design, the gallery examples and these scripts come
from this checkout, the tooling, whose commit is recorded separately. The output
is a complete static site with its transport envelope:

    python3 -B Scripts/build_release_documentation.py --tag 4.0.2 --out /tmp/release-docs --site /tmp/release-site

`python3 -B Scripts/ci.py --lane release-docs` runs it for the newest stable tag.

The tag must be the highest stable version tag unless --allow-older is given.
Corrections listed for the tag in Documentation/Site/corrections.json are applied
to a copy of its catalog and recorded in build-info.json. This builder never
deploys: the Pages deployment admits the `liquid-linux-release-docs` artifact of a
qualified main run; see Documentation/DocumentationTooling.md.
"""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from ci import ROOT, environment, swift
from documentation_catalog import extension_graphs
from build_documentation_site import SiteError, build_site, prepare_navigation_index
from documentation_gallery import GalleryError, run_gallery
from documentation_transport import ARCHIVE, DESCRIPTOR, pack_site
import documentation_corrections

STABLE = re.compile(r'^(\d+)\.(\d+)\.(\d+)$')


def git(*args, cwd=ROOT):
    return subprocess.check_output(['git', *args], cwd=cwd, text=True).strip()


def resolve_release(tag, allow_older=False, tags=None):
    """The tag's commit and date; refuses prereleases and, by default, older releases."""
    if not STABLE.match(tag):
        raise SiteError(f'{tag} is not a stable release version (MAJOR.MINOR.PATCH)')
    tags = tags if tags is not None else git('tag', '--list').split()
    stable = sorted((tuple(map(int, STABLE.match(t).groups())), t) for t in tags if STABLE.match(t))
    if tag not in [t for _, t in stable]:
        raise SiteError(f'Tag {tag} does not exist here; fetch it with: git fetch origin tag {tag}')
    if stable[-1][1] != tag and not allow_older:
        raise SiteError(f'{tag} is not the newest stable release ({stable[-1][1]}); pass --allow-older to preview it')
    return {'tag': tag, 'commit': git('rev-parse', f'refs/tags/{tag}^{{commit}}'),
            'date': git('for-each-ref', f'refs/tags/{tag}', '--format=%(creatordate:iso-strict)')}


def run(command, cwd, env, log):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)
    log.write_text(result.stdout + result.stderr)
    if result.returncode:
        raise SiteError(f'{" ".join(command[:4])} failed: {result.stderr[-2000:]}')
    return result.stdout


def fetch_tags():
    """Stable tags from origin; a CI checkout has none."""
    subprocess.run(['git', 'fetch', '--quiet', '--no-recurse-submodules', 'origin', '+refs/tags/*:refs/tags/*'],
                   cwd=ROOT, check=True)


def build(release, output, env, keep=None, site_dir=None):
    output.mkdir(parents=True, exist_ok=True)
    work_owner = None if keep else tempfile.TemporaryDirectory()
    work = Path(keep or work_owner.name).resolve()
    # The expanded site holds DocC file names with colons, which artifact uploads reject:
    # it stays outside the evidence folder unless --site asks for it.
    site_dir = Path(site_dir).resolve() if site_dir else work / 'site'
    # SwiftPM derives the package identity from the folder name.
    source = work / 'Swift-Liquid'
    if source.exists():
        git('worktree', 'remove', '--force', str(source))
    git('worktree', 'add', '--detach', str(source), release['commit'])
    try:
        emitted = run(swift() + ['package', 'dump-symbol-graph', '--minimum-access-level', 'public'],
                      source, env, output / 'symbols.log')
        directories = re.findall(r'^Files written to (.+)$', emitted, re.M)
        if len(directories) != 1:
            raise SiteError('Swift did not identify one fresh symbol graph directory')
        graph = Path(directories[0]).resolve() / 'Liquid.symbols.json'
        graphs = work / 'symbols'
        shutil.rmtree(graphs, ignore_errors=True)
        graphs.mkdir()
        for path in [graph, *extension_graphs(graph)]:
            shutil.copyfile(path, graphs / path.name)
        # DocC converts a copy of the tagged catalog with the reviewed corrections for this
        # release (Documentation/Site/corrections.json); the tagged checkout stays clean.
        catalog = work / 'catalog' / 'Documentation.docc'
        shutil.rmtree(catalog.parent, ignore_errors=True)
        shutil.copytree(source / 'Sources/Liquid/Documentation.docc', catalog)
        corrections = documentation_corrections.apply(documentation_corrections.load(ROOT), release['tag'],
                                                      source, catalog)
        archive = work / 'Liquid.doccarchive'
        shutil.rmtree(archive, ignore_errors=True)
        tool = ['xcrun', 'docc'] if sys.platform == 'darwin' else ['docc']
        run(tool + ['convert', str(catalog),
                    '--additional-symbol-graph-dir', str(graphs), '--output-dir', str(archive),
                    '--fallback-bundle-identifier', 'org.swift-liquid.Liquid',
                    '--transform-for-static-hosting', '--hosting-base-path', 'Swift-Liquid',
                    '--warnings-as-errors'], source, env, output / 'docc.log')
        (archive / '.nojekyll').write_text('')
        prepare_navigation_index(archive)
        toolchain = run(swift() + ['--version'], source, env, output / 'toolchain.log')
        gallery = run_gallery(tooling=ROOT, source=source, work=work, env=env, swift=swift())
        (output / 'gallery.json').write_text(json.dumps(gallery, indent=2, sort_keys=True) + '\n')
        site = build_site(archive, site_dir, toolchain, gallery, source=source, tooling=ROOT,
                          mode='release', release=release, corrections=corrections)
        site_body = (json.dumps(site, indent=2) + '\n').encode()
        (output / 'site.json').write_bytes(site_body)
        site_archive, transport = pack_site(site_dir, site_body)
        (output / ARCHIVE).write_bytes(site_archive)
        (output / DESCRIPTOR).write_text(json.dumps(transport, indent=2) + '\n')
        return site
    finally:
        git('worktree', 'remove', '--force', str(source))
        if work_owner:
            work_owner.cleanup()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--tag', help='stable release tag; default: the newest stable tag')
    parser.add_argument('--out', type=Path, default=ROOT / 'Artifacts/release-docs')
    parser.add_argument('--allow-older', action='store_true')
    parser.add_argument('--work', type=Path, help='keep intermediate files here')
    parser.add_argument('--site', type=Path, help='also keep the expanded site here, for a local preview')
    parser.add_argument('--fetch-tags', action='store_true', help='fetch the release tags from origin first')
    args = parser.parse_args(argv)
    try:
        if args.fetch_tags:
            fetch_tags()
        tags = [t for t in git('tag', '--list').split() if STABLE.match(t)]
        tag = args.tag or max(tags, key=lambda t: tuple(map(int, t.split('.'))))
        release = resolve_release(tag, args.allow_older)
        site = build(release, args.out.resolve(), environment(), args.work, args.site)
    except (SiteError, GalleryError, documentation_corrections.CorrectionError,
            subprocess.CalledProcessError) as error:
        print('error: ' + str(error), file=sys.stderr)
        return 1
    info = site['buildInformation']
    print(f'Release site for {info["releaseTag"]} ({info["sourceCommit"][:7]}) with tooling '
          f'{(info["toolingCommit"] or "uncommitted")[:7]}: {len(site["files"])} files, '
          f'{site["verifiedLocalLinks"]} local links, {info["galleryExamples"]} examples; transport in {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
