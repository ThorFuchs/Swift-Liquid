#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Versioned corrections to a tagged DocC catalog, and the release quick-start guard.

A published tag cannot change, but its documentation can be wrong about things that
happened after it, such as which site hosts it. Documentation/Site/corrections.json
lists such corrections. Each one names the exact releases it applies to, the exact
original file (by digest), exact text replacements that must each match once, and the
exact result (by digest). The release builder applies them to a copy of the catalog,
never to the tagged checkout, and records them in build-info.json; the deployment
admission recomputes the expected records from the same file.

Importing this module is pure: no Swift, no network, no subprocess.
"""
import hashlib
import json
from pathlib import Path
import re

CORRECTIONS = 'Documentation/Site/corrections.json'
CATALOG = 'Sources/Liquid/Documentation.docc/'
QUICK_START = 'data/documentation/documentation/gettingstarted.json'
STABLE = re.compile(r'^(\d+)\.(\d+)\.(\d+)$')
SHA256 = re.compile(r'^[0-9a-f]{64}$')
REPOSITORY = 'https://github.com/ThorFuchs/Swift-Liquid'


class CorrectionError(ValueError):
    pass


def check(condition, message):
    if not condition:
        raise CorrectionError(message)


def validate_config(config):
    """The file's shape; returns the entries. Unknown keys and loose values fail."""
    check(isinstance(config, dict) and config.get('schemaVersion') == 1
          and set(config) == {'schemaVersion', 'about', 'corrections'}
          and isinstance(config['corrections'], list), 'Unsupported corrections file')
    seen = set()
    for entry in config['corrections']:
        check(isinstance(entry, dict) and set(entry) == {'id', 'releases', 'path', 'originalSHA256',
                                                         'correctedSHA256', 'reason', 'replacements'},
              'Correction entries need exactly id, releases, path, digests, reason and replacements')
        check(isinstance(entry['id'], str) and re.fullmatch(r'[a-z0-9.-]+', entry['id'])
              and entry['id'] not in seen, 'Correction ids must be unique slugs')
        seen.add(entry['id'])
        check(isinstance(entry['releases'], list) and entry['releases']
              and all(isinstance(tag, str) and STABLE.match(tag) for tag in entry['releases']),
              f'{entry["id"]}: corrections apply to named stable releases only')
        path = entry['path']
        check(isinstance(path, str) and path.startswith(CATALOG) and path.endswith('.md')
              and '..' not in Path(path).parts, f'{entry["id"]}: only catalog articles can be corrected')
        check(all(isinstance(entry[key], str) and SHA256.match(entry[key])
                  for key in ['originalSHA256', 'correctedSHA256'])
              and entry['originalSHA256'] != entry['correctedSHA256'], f'{entry["id"]}: exact digests required')
        check(isinstance(entry['reason'], str) and entry['reason'].strip(), f'{entry["id"]}: reason required')
        check(isinstance(entry['replacements'], list) and entry['replacements']
              and all(isinstance(r, dict) and set(r) == {'find', 'replace'}
                      and isinstance(r['find'], str) and isinstance(r['replace'], str)
                      and r['find'] and r['find'] != r['replace'] for r in entry['replacements']),
              f'{entry["id"]}: replacements need distinct non-empty find and replace text')
    return config['corrections']


def load(tooling):
    return json.loads((Path(tooling) / CORRECTIONS).read_text())


def record(entry):
    return {key: entry[key] for key in ['id', 'path', 'originalSHA256', 'correctedSHA256']}


def expected(config, tag):
    """The provenance records a release site for this tag must carry, in file order."""
    return [record(entry) for entry in validate_config(config) if tag in entry['releases']]


def correct(entry, original):
    """One entry applied to the original bytes; every find must occur exactly once."""
    check(hashlib.sha256(original).hexdigest() == entry['originalSHA256'],
          f'{entry["id"]}: {entry["path"]} differs from the reviewed original')
    text = original.decode('utf-8')
    for replacement in entry['replacements']:
        count = text.count(replacement['find'])
        check(count == 1, f'{entry["id"]}: expected one match of {replacement["find"]!r}, found {count}')
        text = text.replace(replacement['find'], replacement['replace'])
    body = text.encode('utf-8')
    check(hashlib.sha256(body).hexdigest() == entry['correctedSHA256'],
          f'{entry["id"]}: corrected {entry["path"]} differs from the reviewed result')
    return body


def apply(config, tag, source, catalog):
    """Write the corrections for this tag into a copy of the catalog; returns the records.

    `source` is the tagged checkout (read only); `catalog` is the copied
    Documentation.docc folder that DocC will convert.
    """
    records = []
    for entry in validate_config(config):
        if tag not in entry['releases']:
            continue
        relative = entry['path'][len(CATALOG):]
        target = Path(catalog) / relative
        check(target.is_file(), f'{entry["id"]}: {relative} is missing from the catalog copy')
        original = (Path(source) / entry['path']).read_bytes()
        check(target.read_bytes() == original, f'{entry["id"]}: catalog copy differs from the tagged source')
        target.write_bytes(correct(entry, original))
        records.append(record(entry))
    return records


def verify_quick_start(body, tag):
    """The release site's Getting Started installs this release and does not claim to track main."""
    text = body.decode('utf-8') if isinstance(body, bytes) else body
    check('tracks development on' not in text,
          'Getting Started on a release site still says the site tracks development on main')
    tags = set(re.findall(re.escape(REPOSITORY) + r'/releases/tag/([^"\\)\s]+)', text))
    check(tags <= {tag}, f'Getting Started on the {tag} site selects another release: {sorted(tags - {tag})}')
    check(tag in tags or REPOSITORY + '/releases/latest' in text,
          f'Getting Started on the {tag} site does not say which release to install')
