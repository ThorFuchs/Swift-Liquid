#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Adapted from Swift-JSON's documentation site builder; Copyright 2026 Thor Fuchs.
# Modified for one Liquid catalog, stable existing routes and source-bound receipts.
# The landing page, its template mechanism and the DocC header follow Swift Math
# Engine's Docs/Site and Scripts/Docs/site.py (Apache-2.0, Copyright 2026 Thor Fuchs).
"""Build a base-path-aware landing page around the qualified native DocC catalog."""
import datetime
import hashlib
from html import escape
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from urllib.parse import unquote, urlsplit
from ci import ROOT, source_snapshot
from documentation_corrections import QUICK_START, CorrectionError, verify_quick_start

BASE_PATH = '/Swift-Liquid'
SITE_CONFIG = 'Documentation/Site/site.json'
REPOSITORY = 'https://github.com/ThorFuchs/Swift-Liquid'
GUIDES = ['gettingstarted', 'commandline', 'testingandconformance', 'renderingandpartials',
          'templateinspection', 'partialdependencies', 'rendermetrics', 'limitsandconcurrency']
GUIDE_PATH = 'documentation/documentation'


def prepare_navigation_index(archive):
    """Retain legacy article URLs across DocC Render's optional-locale routing.

    On Swift 6.4, /documentation/documentation/article is interpreted with a
    `documentation` locale when fetching the navigator. Serve the unchanged
    catalog index at that path too; never rewrite generated JavaScript or URLs.
    """
    source = archive / 'index/index.json'
    index = json.loads(source.read_text())
    if not index.get('interfaceLanguages', {}).get('swift'):
        raise ValueError('Missing Swift DocC navigator entries')
    alias = archive / 'index/documentation/index.json'
    alias.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, alias)


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.urls = []

    def handle_starttag(self, tag, attrs):
        self.urls.extend(value for key, value in attrs if key in ('href', 'src') and value)


def verify_site(site):
    root = site.resolve()
    count = 0
    for path in sorted(site.rglob('*')):
        if path.is_symlink():
            raise ValueError('Unexpected link in documentation site: ' + str(path.relative_to(site)))
        if not path.is_file():
            continue
        if path.suffix in ('.html', '.json', '.js', '.css', '.txt', '.xml'):
            text = path.read_text()
            if re.search(r'/Users/thorfuchs/|github_pat_[A-Za-z0-9_]{30,}|gh[pousr]_[A-Za-z0-9]{30,}|-----BEGIN .*PRIVATE KEY-----', text):
                raise ValueError('Private content marker in documentation site')
        if path.suffix != '.html':
            continue
        links = Links(); links.feed(path.read_text())
        for raw in links.urls:
            url = urlsplit(raw)
            if url.scheme or url.netloc or not url.path:
                continue
            target = unquote(url.path)
            if target.startswith('/'):
                if not target.startswith(BASE_PATH + '/'):
                    raise ValueError('Local link outside project base path: ' + raw)
                candidate = site / target[len(BASE_PATH) + 1:]
            else:
                candidate = path.parent / target
            candidate = candidate.resolve()
            if candidate != root and root not in candidate.parents:
                raise ValueError('Local documentation link escapes site: ' + raw)
            if not candidate.is_file() and not (candidate / 'index.html').is_file():
                raise ValueError('Missing local documentation route or asset: ' + raw)
            count += 1
    return count


def verify_docc_routes(site):
    """Check routes that the client renders from JSON rather than HTML anchors."""
    routes = set()
    pages = list((site / 'data/documentation').rglob('*.json'))
    if not pages:
        raise ValueError('Missing DocC page data')
    for page in pages:
        data = json.loads(page.read_text())
        for reference in data.get('references', {}).values():
            url = reference.get('url', '')
            if url.startswith('/documentation/'):
                routes.add(url)
        for variant in data.get('variants', []):
            routes.update(variant.get('paths', []))
    def collect(entries):
        for entry in entries:
            if 'path' in entry:
                routes.add(entry['path'])
            collect(entry.get('children', []))
    index = json.loads((site / 'index/index.json').read_text())
    collect(index.get('interfaceLanguages', {}).get('swift', []))
    for route in sorted(routes):
        path = unquote(urlsplit(route).path).lstrip('/')
        target = (site / path).resolve()
        if site.resolve() not in target.parents:
            raise ValueError('DocC JSON route escapes site: ' + route)
        if not (target / 'index.html').is_file() or not (site / 'data' / (path + '.json')).is_file():
            raise ValueError('Missing DocC JSON route or page data: ' + route)
    return len(routes)


class SiteError(ValueError):
    pass


def render_template(text, flags, resolve):
    """`<!-- if:FLAG -->`, `<!-- if-not:FLAG -->` blocks and `{{key}}` values; unknown keys fail."""
    for _ in range(8):
        changed = re.sub(r'<!-- if:([^ >]+) -->\n?(.*?)<!-- endif:\1 -->\n?',
                         lambda m: m.group(2) if m.group(1) in flags else '', text, flags=re.S)
        changed = re.sub(r'<!-- if-not:([^ >]+) -->\n?(.*?)<!-- endif-not:\1 -->\n?',
                         lambda m: '' if m.group(1) in flags else m.group(2), changed, flags=re.S)
        if changed == text:
            break
        text = changed
    if re.search(r'<!-- (?:end)?if', text):
        raise SiteError('Unbalanced conditional block in the site template')
    return re.sub(r'\{\{([a-z_]+(?::[A-Za-z0-9_./-]+)?)\}\}', lambda m: resolve(m.group(1)), text)


def inline_text(fragments):
    """Plain text of a DocC abstract."""
    parts = []
    for fragment in fragments or []:
        if 'text' in fragment:
            parts.append(fragment['text'])
        elif 'code' in fragment:
            parts.append(fragment['code'])
        elif fragment.get('type') == 'reference':
            parts.append(fragment.get('identifier', '').rsplit('/', 1)[-1])
        parts.extend(inline_text(fragment.get('inlineContent')))
    return ''.join(parts)


def git(cwd, *args):
    return subprocess.check_output(['git', *args], cwd=cwd, text=True).strip()


def checkout_state(path):
    """Commit and cleanliness of a checkout; a dirty checkout claims no commit."""
    path = Path(path).resolve()
    top = subprocess.run(['git', 'rev-parse', '--show-toplevel'], cwd=path, capture_output=True, text=True)
    clean = top.returncode == 0 and Path(top.stdout.strip()).resolve() == path
    if clean:
        clean = not subprocess.check_output(['git', 'status', '--porcelain'], cwd=path).strip()
    head = git(path, 'rev-parse', 'HEAD') if top.returncode == 0 else None
    return {'commit': head if clean else None, 'head': head, 'clean': clean}


def package_version(source, config):
    spec = config['version']
    match = re.search(spec['pattern'], (Path(source) / spec['file']).read_text())
    return match.group(1) if match else None


def format_date(stamp):
    day = datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00'))
    return f'{day.day} {day.strftime("%B %Y")}'


class Landing:
    """Values and HTML fragments of the landing page and the DocC header bar."""

    def __init__(self, config, tooling, source, site, gallery, context):
        self.config, self.tooling, self.source, self.site = config, Path(tooling), Path(source), Path(site)
        self.gallery, self.context = gallery, context
        self.flags = set(context['flags'])
        self.ids = 0
        repository = 'https://github.com/' + config['repository']
        sha = context['sha']
        self.values = {
            'title': config['title'], 'repository': config['repository'], 'repo_url': repository,
            'site_root': BASE_PATH + '/', 'version': context['version'], 'package_version': context['packageVersion'],
            'tracks': context['tracks'], 'sha': sha or 'uncommitted', 'sha_short': (sha or context['head'] or 'local')[:7],
            'source_tree': f'{repository}/tree/{sha or context["head"] or "main"}',
            'source_blob': f'{repository}/blob/{sha or context["head"] or "main"}',
            'release_url': context['releaseURL'], 'release_date': context.get('releaseDate') or '',
            'preview_title': context.get('previewTitle', ''), 'preview_text': context.get('previewText', ''),
            'build_date': context['sourceDate'], 'docc_label': context['doccLabel'],
        }
        requirement = (f'from: "{context["packageVersion"]}"' if re.fullmatch(r'\d+\.\d+\.\d+', context['packageVersion'] or '')
                       else 'branch: "main"')
        self.values['package_line'] = escape(f'.package(url: "{repository}.git", {requirement})')
        pins = json.loads((self.source / config['pins']).read_text())
        golden, shopify, probes = pins['goldenLiquid'], pins['shopifyLiquid'], pins['authoredProbes']
        self.pins = {
            'shopify_version': shopify['version'], 'shopify_short': shopify['commit'][:7],
            'shopify_url': f'{shopify["repository"]}/tree/{shopify["commit"]}',
            'golden_cases': f'{golden["cases"]:,}', 'golden_short': golden['commit'][:7],
            'golden_url': f'{golden["repository"]}/tree/{golden["commit"]}', 'probe_cases': f'{probes["cases"]:,}'}

    def next_id(self, stem):
        self.ids += 1
        return f'{stem}-{self.ids}'

    def route(self, path):
        if not (self.site / path / 'index.html').is_file():
            raise SiteError('Missing DocC route for the landing page: ' + path)
        return path + '/'

    def code(self, text, label=None, link=None, output=False, note=None):
        identifier = self.next_id('code')
        button = f'<button class="copy" type="button" data-copy="{identifier}">Copy</button>'
        css = 'code output' if output else 'code'
        verified = f'<p class="verified">{note}</p>' if note else ''
        if label:
            source = f'<a href="{escape(link)}">Source</a>' if link else ''
            header = f'<div class="file"><span>{escape(label)}</span><span class="file-actions">{source}{button}</span></div>'
            return f'<div class="{css} labelled">{header}<pre id="{identifier}"><code>{escape(text)}</code></pre>{verified}</div>'
        return f'<div class="{css}">{button}<pre id="{identifier}"><code>{escape(text)}</code></pre>{verified}</div>'

    def example_file(self, example, name):
        if example not in self.gallery['examples'] or name not in self.gallery['examples'][example]['files']:
            raise SiteError(f'The site template shows {example}/{name}, which is not a listed example file')
        path = f'{self.config["gallery"]["inputs"]}/{example}/{name}'
        return self.code(self.gallery['examples'][example]['files'][name], name, f'{self.tooling_blob()}/{path}')

    def tooling_blob(self):
        return f'https://github.com/{self.config["repository"]}/blob/{self.context["toolingHead"] or "main"}'

    def snippet(self, name):
        if name not in self.gallery['snippets']:
            raise SiteError('Unknown gallery snippet ' + name)
        return self.code(self.gallery['snippets'][name], 'main.swift', f'{self.tooling_blob()}/{self.config["gallery"]["main"]}')

    def verified_note(self):
        return (f'Ran in this build with {escape(self.gallery["liquidVersion"])} at {self.values["sha_short"]}; '
                'equal to the expected output.')

    def output(self, example):
        if example not in self.gallery['examples']:
            raise SiteError('Unknown gallery example ' + example)
        return self.code(self.gallery['examples'][example]['stdout'], 'Output', output=True, note=self.verified_note())

    def gallery_html(self):
        cards = []
        for example in self.config['gallery']['examples']:
            identifier = example['id']
            tabs, panels = [], []
            entries = [(name, 'file', name) for name in example['files']] + [('Swift', 'snippet', identifier)]
            for index, (label, kind, value) in enumerate(entries):
                tab, panel = f'tab-{identifier}-{index}', f'panel-{identifier}-{index}'
                selected = 'true' if index == 0 else 'false'
                tabs.append(f'<button type="button" role="tab" id="{tab}" aria-controls="{panel}" aria-selected="{selected}">{escape(label)}</button>')
                body = self.example_file(identifier, value) if kind == 'file' else self.snippet(value)
                panels.append(f'<div class="tab-panel" role="tabpanel" id="{panel}" aria-labelledby="{tab}">{body}</div>')
            guide = self.route(f'{GUIDE_PATH}/{example["guide"]}')
            title = self.guide_title(example['guide'])
            folder = f'https://github.com/{self.config["repository"]}/tree/{self.context["toolingHead"] or "main"}/{self.config["gallery"]["inputs"]}/{identifier}'
            cards.append(f"""    <article class="example" id="example-{identifier}" aria-labelledby="title-{identifier}">
      <header><p class="eyebrow">{escape(example['eyebrow'])}</p><h3 id="title-{identifier}">{escape(example['title'])}</h3><p>{escape(example['summary'])}</p></header>
      <div class="example-grid">
        <div class="inputs"><div class="tabs" role="tablist" aria-label="Files of {escape(example['title'])}">{''.join(tabs)}</div>{''.join(panels)}</div>
        <div class="result">{self.output(identifier)}</div>
      </div>
      <p class="links"><a href="{guide}">{escape(title)}</a> · <a href="{escape(folder)}">Example files</a></p>
    </article>""")
        return '\n'.join(cards)

    def gallery_nav(self):
        items = [f'      <li><a href="#example-{e["id"]}">{escape(e["eyebrow"])}</a></li>' for e in self.config['gallery']['examples']]
        items.append('      <li><a href="#cli">Command line</a></li>')
        return '\n'.join(items)

    def cli_html(self):
        blocks = []
        for command in self.config['gallery']['cli']:
            result = self.gallery['cli'][command['id']]
            stream = 'standard error' if result['stream'] == 'stderr' else 'standard output'
            note = f'Exit status {result["exit"]}, {stream}; observed in this build and equal to the expected output.'
            blocks.append(f'<p class="note">In <code>{escape(self.config["gallery"]["inputs"])}/{escape(command["folder"])}</code>:</p>'
                          + self.code('$ ' + result['command'] + '\n' + result['text'], output=True, note=note))
        return '\n'.join(blocks)

    def guide_data(self, slug):
        path = self.site / 'data' / GUIDE_PATH / (slug + '.json')
        if not path.is_file():
            raise SiteError('Missing DocC guide for the landing page: ' + slug)
        return json.loads(path.read_text())

    def guide_title(self, slug):
        return self.guide_data(slug).get('metadata', {}).get('title', slug)

    def guide_cards(self):
        library = json.loads((self.site / 'data/documentation/liquid.json').read_text())
        cards = [f'      <li class="lib"><a href="{self.route("documentation/liquid")}"><strong>Liquid</strong>'
                 f'<span class="abstract">{escape(inline_text(library.get("abstract")))}</span>'
                 f'<span class="meta">Library reference · every public declaration</span></a></li>']
        for slug in self.config['guides']:
            data = self.guide_data(slug)
            cards.append(f'      <li><a href="{self.route(GUIDE_PATH + "/" + slug)}"><strong>{escape(data.get("metadata", {}).get("title", slug))}</strong>'
                         f'<span class="abstract">{escape(inline_text(data.get("abstract")))}</span><span class="meta">Guide</span></a></li>')
        return '\n'.join(cards)

    def value(self, key):
        if key in self.values:
            return escape(str(self.values[key]), quote=True) if key not in ('package_line',) else self.values[key]
        kind, _, name = key.partition(':')
        if kind == 'doc':
            return self.route('documentation/' + name)
        if kind == 'guide':
            return self.route(GUIDE_PATH + '/' + name)
        if kind == 'file':
            example, _, file = name.partition('/')
            return self.example_file(example, file)
        if kind == 'snippet':
            return self.snippet(name)
        if kind == 'output':
            return self.output(name)
        if kind == 'pin' and name in self.pins:
            return escape(self.pins[name])
        generated = {'gallery': self.gallery_html, 'gallery_nav': self.gallery_nav, 'cli': self.cli_html,
                     'guide_cards': self.guide_cards}
        if key in generated:
            return generated[key]()
        raise SiteError('Unknown site template value ' + key)

    def page(self):
        template = (self.tooling / self.config['template']).read_text()
        return render_template(template, self.flags, self.value)

    def docc_header(self):
        header = (self.tooling / self.config['docc']['header']).read_text()
        return render_template(header, self.flags, self.value)


def deep_merge(base, over):
    merged = dict(base)
    for key, value in over.items():
        merged[key] = deep_merge(merged[key], value) if isinstance(value, dict) and isinstance(merged.get(key), dict) else value
    return merged


def decorate_docc(site, config, tooling, header):
    """Site colours over DocC's theme and a bar that leads back to the landing page."""
    theme_path = site / 'theme-settings.json'
    own = json.loads(theme_path.read_text()) if theme_path.is_file() else {}
    theme = json.loads((Path(tooling) / config['docc']['theme']).read_text())
    theme_path.write_text(json.dumps(deep_merge(own, theme), indent=2) + '\n')
    template = f'<template id="custom-header">{header}</template>'
    count = 0
    for page in sorted(site.rglob('*.html')):
        if page == site / 'index.html':
            continue
        text = page.read_text()
        if 'id="custom-header"' in text:
            raise SiteError('DocC page already has a custom header: ' + str(page.relative_to(site)))
        text, replaced = re.subn(r'(<body[^>]*>)', lambda m: m.group(1) + template, text, count=1)
        if not replaced:
            raise SiteError('DocC page without a body: ' + str(page.relative_to(site)))
        page.write_text(text)
        count += 1
    return count


def label_context(mode, version, source_state, tooling_state, release=None):
    """What the site says it documents. A main or local build never calls itself a release."""
    repository = 'https://github.com/ThorFuchs/Swift-Liquid'
    sha = source_state['commit']
    context = {'packageVersion': version or 'development', 'sha': sha, 'head': source_state['head'],
               'toolingHead': tooling_state['head'], 'flags': []}
    if mode == 'release':
        if not release or not sha or not tooling_state['clean']:
            raise SiteError('A release site needs a clean release checkout, clean tooling and a tag')
        if release['commit'] != sha:
            raise SiteError(f'Tag {release["tag"]} names {release["commit"]}, but the documented source is {sha}')
        if version != release['tag']:
            raise SiteError(f'The source says version {version}, but the release is {release["tag"]}')
        context.update(tracks='release', version=release['tag'], releaseURL=f'{repository}/releases/tag/{release["tag"]}',
                       releaseDate=format_date(release['date']), doccLabel=f'Documentation for {release["tag"]}',
                       flags=['release'])
    elif mode == 'main':
        after = f' (after {version})' if version else ''
        context.update(tracks='main', version='main', releaseURL=f'{repository}/tree/{sha or "main"}',
                       doccLabel=(f'Development build of main at {sha[:7]}{after}' if sha
                                  else f'Local preview with uncommitted changes{after}'),
                       previewTitle='Development build.' if sha else 'Local preview.',
                       previewText=(f'This site documents main at {sha[:7]}{after}, which is not a published release. '
                                    'Each release attaches the compiled DocC archive of its exact source.') if sha else
                                   'Built from a checkout with uncommitted changes; its commit does not describe this content.',
                       flags=['preview'])
    else:
        raise SiteError('Unknown documentation mode ' + str(mode))
    return context


def build_site(archive, output, toolchain, gallery, *, source=ROOT, tooling=ROOT, mode='main', release=None,
               corrections=()):
    """Assemble the DocC archive, the landing page and the gallery into one site."""
    source, tooling = Path(source).resolve(), Path(tooling).resolve()
    config = json.loads((tooling / SITE_CONFIG).read_text())
    if output.exists():
        shutil.rmtree(output)
    shutil.copytree(archive, output, symlinks=True)
    source_state, tooling_state = checkout_state(source), checkout_state(tooling)
    version = package_version(source, config)
    context = label_context(mode, version, source_state, tooling_state, release)
    context['sourceDate'] = format_date(git(source, 'log', '-1', '--format=%cI', 'HEAD'))
    for entry in config['toolingFiles']:
        target = output / entry['to']
        if target.exists():
            raise SiteError('Site file would replace a DocC file: ' + entry['to'])
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(tooling / entry['from'], target)
    for entry in config.get('sourceFiles', []):
        if (source / entry['from']).is_file():
            target = output / entry['to']
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source / entry['from'], target)
            context['flags'].append(entry['flag'])
    landing = Landing(config, tooling, source, output, gallery, context)
    docc_pages = decorate_docc(output, config, tooling, landing.docc_header())
    (output / 'index.html').write_text(landing.page())
    run_id = os.environ.get('GITHUB_RUN_ID', '')
    run_url = REPOSITORY + '/actions/runs/' + run_id if run_id.isdigit() else None
    if mode == 'main':
        inventory = source_snapshot() if source == ROOT else None
        info = {'schemaVersion': 1, 'documentationTracks': 'main', 'sourceCommit': source_state['commit'],
                'sourceInventorySHA256': hashlib.sha256(json.dumps(inventory, sort_keys=True).encode()).hexdigest(),
                'toolchain': toolchain.splitlines()[0],
                'runURL': run_url,
                'sourceState': 'clean' if source_state['clean'] else 'local-preview'}
    else:
        info = {'schemaVersion': 1, 'documentationTracks': 'release', 'releaseTag': release['tag'],
                'sourceCommit': source_state['commit'], 'sourceTree': git(source, 'rev-parse', 'HEAD^{tree}'),
                'toolchain': toolchain.splitlines()[0], 'sourceState': 'clean',
                # The tooling is this checkout: the deployment admission binds it to the qualified main run.
                'toolingTree': git(tooling, 'rev-parse', 'HEAD^{tree}') if tooling_state['clean'] else None,
                'toolingInventorySHA256': hashlib.sha256(json.dumps(
                    source_snapshot() if tooling == ROOT else None, sort_keys=True).encode()).hexdigest(),
                'runURL': run_url, 'documentationCorrections': list(corrections)}
    info.update({'packageVersion': context['packageVersion'], 'toolingCommit': tooling_state['commit'],
                 'toolingState': 'clean' if tooling_state['clean'] else 'local-preview',
                 'galleryExamples': len(gallery['examples']), 'galleryCommands': len(gallery['cli']),
                 'galleryOutputSHA256': gallery['sha256'], 'galleryLiquidVersion': gallery['liquidVersion']})
    (output / 'build-info.json').write_text(json.dumps(info, indent=2) + '\n')
    if (output / 'index/documentation/index.json').read_bytes() != (output / 'index/index.json').read_bytes():
        raise ValueError('Legacy article navigator differs from the catalog index')
    for route in ['documentation/liquid'] + [GUIDE_PATH + '/' + slug for slug in GUIDES]:
        folder = output / route
        if not (folder / 'index.html').is_file():
            raise ValueError('Missing qualified DocC route: ' + str(folder.relative_to(output)))
        if not (output / 'data' / (route + '.json')).is_file():
            raise ValueError('Missing qualified DocC page data: ' + route)
    if mode == 'release':
        try:
            verify_quick_start((output / QUICK_START).read_bytes(), release['tag'])
        except CorrectionError as error:
            raise SiteError(str(error)) from error
    elif corrections:
        raise SiteError('Catalog corrections belong to release sites only')
    verify_labels(output)
    links = verify_site(output)
    docc_routes = verify_docc_routes(output)
    files = [{'path': str(p.relative_to(output)), 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()}
             for p in sorted(output.rglob('*')) if p.is_file()]
    return {'status': 'passed', 'basePath': BASE_PATH, 'qualifiedGuideRoutes': GUIDES,
            'verifiedLocalLinks': links, 'verifiedDocCRoutes': docc_routes, 'decoratedDocCPages': docc_pages,
            'buildInformation': info, 'files': files}


def verify_labels(site):
    """The landing page, every DocC header bar and build-info.json describe the same revision."""
    info = json.loads((site / 'build-info.json').read_text())
    page = (site / 'index.html').read_text()
    meta = dict(re.findall(r'<meta name="swift-liquid-docs:(\w+)" content="([^"]*)">', page))
    commit = info.get('sourceCommit') or 'uncommitted'
    if meta.get('version') != info.get('packageVersion') or meta.get('commit') != commit \
            or meta.get('tracks') != info.get('documentationTracks'):
        raise SiteError('Landing page metadata differs from build-info.json (stale metadata)')
    release = info.get('documentationTracks') == 'release'
    if release != ('class="preview-banner"' not in page):
        raise SiteError('A release site must not carry the preview banner, and any other site must')
    if release and (info.get('releaseTag') != info.get('packageVersion') or info.get('sourceState') != 'clean'):
        raise SiteError('A release site must document the clean source of its tag')
    if not release and info.get('releaseTag'):
        raise SiteError('A main or local build cannot be labelled as a release')
    marker = f'data-swift-liquid-docs-version="{info.get("packageVersion")}" data-swift-liquid-docs-commit="{commit}"'
    for docc in sorted(site.rglob('*.html')):
        if docc != site / 'index.html' and marker not in docc.read_text():
            raise SiteError('DocC header differs from build-info.json: ' + str(docc.relative_to(site)))
