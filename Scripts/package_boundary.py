#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""The 4.0 root dependency allow-list (ADR-0001), shared by the public and installation gates.

Exactly one package, Swift-JSON at its canonical URL, may appear, and only its `JSON`
product may be used. Anything else needs a new decision record.
"""
import re

ALLOWED_IDENTITY = 'swift-json'
ALLOWED_URL = 'https://github.com/ThorFuchs/Swift-JSON.git'
ALLOWED_PRODUCTS = {'JSON'}
OWN_IDENTITY = 'swift-liquid'

_PACKAGE = re.compile(r'\.package\s*\(')
_PACKAGE_URL = re.compile(r'\.package\s*\(\s*url:\s*"([^"]+)"')
_PRODUCT = re.compile(r'\.product\s*\(\s*name:\s*"([^"]+)"\s*,\s*package:\s*"([^"]+)"\s*\)')


def check_manifest_source(text):
    """Check `Package.swift` text without a toolchain. Returns a list of violations."""
    problems = []
    declared = len(_PACKAGE.findall(text))
    urls = _PACKAGE_URL.findall(text)
    if declared != 1 or urls != [ALLOWED_URL]:
        problems.append(f'Root dependencies must be exactly {ALLOWED_URL}; found {declared} package(s): {urls}')
    products = set(_PRODUCT.findall(text))
    unexpected = {(name, package) for name, package in products
                  if name not in ALLOWED_PRODUCTS or package.lower() != ALLOWED_IDENTITY}
    if unexpected:
        problems.append(f'Only the Swift-JSON JSON product may be used; found {sorted(unexpected)}')
    if len(re.findall(r'\.product\s*\(', text)) != len(_PRODUCT.findall(text)):
        problems.append('Every .product(...) dependency must name one product and its package literally')
    return problems


def _source_control_url(dependency):
    for kind in ('sourceControl', 'scm'):
        for entry in dependency.get(kind, []):
            remote = entry.get('location', {}).get('remote', [])
            if remote:
                value = remote[0]
                return entry.get('identity'), value.get('urlString') if isinstance(value, dict) else value
            return entry.get('identity'), None
    return None, None


def check_dumped_manifest(manifest, require_dependency):
    """Check `swift package dump-package` output. Returns a list of violations.

    Published anchors before 4.0 have an empty graph; `require_dependency` is True for
    4.x manifests, where Swift-JSON must be present.
    """
    problems = []
    dependencies = manifest.get('dependencies', [])
    if not dependencies and not require_dependency:
        return problems
    if len(dependencies) != 1:
        return [f'Expected exactly one package dependency, found {len(dependencies)}']
    identity, url = _source_control_url(dependencies[0])
    if identity != ALLOWED_IDENTITY or url != ALLOWED_URL:
        problems.append(f'Unexpected package dependency {identity} at {url}')
    for target in manifest.get('targets', []):
        for dependency in target.get('dependencies', []):
            product = dependency.get('product')
            if product and (product[0] not in ALLOWED_PRODUCTS or (product[1] or '').lower() != ALLOWED_IDENTITY):
                problems.append(f'Target {target.get("name")} uses unexpected product {product[:2]}')
    return problems


def check_pins(resolved, own_revision=None, own_version=None):
    """Check a consumer's `Package.resolved`. Returns (problems, Swift-JSON pin or None)."""
    problems, json_pin = [], None
    for pin in resolved.get('pins', []):
        identity = pin.get('identity')
        if identity == OWN_IDENTITY:
            if own_revision and pin.get('state') != {'revision': own_revision, 'version': own_version}:
                problems.append('Swift-Liquid resolved an unexpected revision')
        elif identity == ALLOWED_IDENTITY and pin.get('location') == ALLOWED_URL:
            json_pin = pin
        else:
            problems.append(f'Unexpected resolved package {identity}')
    return problems, json_pin


def _self_test():
    good = ('dependencies: [.package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: "1.13.0")],\n'
            '.target(name: "Liquid", dependencies: [.product(name: "JSON", package: "swift-json")])')
    assert check_manifest_source(good) == []
    second_package = good.replace('],\n', ', .package(url: "https://example.com/Other.git", from: "1.0.0")],\n', 1)
    assert check_manifest_source(second_package), 'A planted second package must fail'
    second_product = good.replace('package: "swift-json")', 'package: "swift-json"), '
                                  '.product(name: "JSONSchema", package: "swift-json")')
    assert check_manifest_source(second_product), 'A planted second Swift-JSON product must fail'
    assert check_manifest_source('dependencies: [],'), 'An empty graph must fail for the 4.x root'
    dumped = {'dependencies': [{'sourceControl': [{'identity': 'swift-json',
              'location': {'remote': [{'urlString': ALLOWED_URL}]}}]}],
              'targets': [{'name': 'Liquid', 'dependencies': [{'product': ['JSON', 'swift-json', None, None]}]}]}
    assert check_dumped_manifest(dumped, True) == []
    assert check_dumped_manifest({'dependencies': [], 'targets': []}, False) == []
    assert check_dumped_manifest({'dependencies': [], 'targets': []}, True)
    extra = {**dumped, 'targets': dumped['targets'] + [
        {'name': 'LiquidCLI', 'dependencies': [{'product': ['JSONSchema', 'swift-json', None, None]}]}]}
    assert check_dumped_manifest(extra, True), 'A dumped second product must fail'
    other = {'pins': [{'identity': 'swift-collections', 'location': 'https://example.com/x.git', 'state': {}}]}
    assert check_pins(other)[0], 'A resolved second package must fail'


_self_test()
