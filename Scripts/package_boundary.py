#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""The root dependency allow-list (ADR-0001, ADR-0002), shared by the public and installation gates.

Swift-JSON at its canonical URL, with only its `JSON` product, is the core dependency.
Since 4.2, the `Liquid` target may also use Swift-JSON's `JSONSchema` product, which
checks typed-template contracts against host schemas (ADR-0001 amendment 2026-12-26).
Since 4.1, Swift-GFM (`SwiftGFM`) and Swift-Highlight (`SwiftHighlight`) may also appear,
used only by the `LiquidJekyll` target and only under the `Jekyll` trait, so a consumer of
`Liquid` alone never resolves them. Since 4.3, swift-syntax (`SwiftSyntaxMacros`,
`SwiftCompilerPlugin`, and `SwiftSyntaxMacrosGenericTestSupport` for the tests) may appear,
used only by the macro plugin and its tests and only under the `Macros` trait (ADR-0004
amendment, #112). Anything else needs a new decision record.
"""
import re

ALLOWED_IDENTITY = 'swift-json'
ALLOWED_URL = 'https://github.com/ThorFuchs/Swift-JSON.git'
ALLOWED_PRODUCTS = {'JSON'}
# ADR-0001 amendment 2026-12-26: typed templates validate with Swift-JSON's JSONSchema.
SCHEMA_PRODUCT = 'JSONSchema'
SCHEMA_TARGET = 'Liquid'
OWN_IDENTITY = 'swift-liquid'
# ADR-0002: identity -> (URL, products), for the LiquidJekyll target behind the Jekyll trait.
JEKYLL_PACKAGES = {
    'swift-gfm': ('https://github.com/ThorFuchs/Swift-GFM.git', {'SwiftGFM'}),
    'swift-highlight': ('https://github.com/ThorFuchs/Swift-Highlight.git', {'SwiftHighlight'}),
}
JEKYLL_TARGET = 'LiquidJekyll'
JEKYLL_TRAIT = 'Jekyll'
# ADR-0004 amendment (#112): identity -> (URL, products), for the macro plugin behind the Macros trait.
MACRO_PACKAGES = {
    'swift-syntax': ('https://github.com/swiftlang/swift-syntax.git',
                     {'SwiftSyntaxMacros', 'SwiftCompilerPlugin', 'SwiftSyntaxMacrosGenericTestSupport'}),
}
MACRO_TARGETS = {'LiquidMacroPlugin', 'LiquidMacroTests'}
MACRO_TRAIT = 'Macros'
# Every package that only a trait brings in: identity -> (URL, products, targets, trait).
TRAIT_PACKAGES = {
    **{identity: (url, products, {JEKYLL_TARGET}, JEKYLL_TRAIT) for identity, (url, products) in JEKYLL_PACKAGES.items()},
    **{identity: (url, products, MACRO_TARGETS, MACRO_TRAIT) for identity, (url, products) in MACRO_PACKAGES.items()},
}

_PACKAGE = re.compile(r'\.package\s*\(')
_PACKAGE_URL = re.compile(r'\.package\s*\(\s*url:\s*"([^"]+)"')
_PRODUCT = re.compile(r'\.product\s*\(\s*name:\s*"([^"]+)"\s*,\s*package:\s*"([^"]+)"\s*'
                      r'(,\s*condition:\s*\.when\(\s*traits:\s*\[\s*"([^"]+)"\s*\]\s*\)\s*)?\)')


def check_manifest_source(text):
    """Check `Package.swift` text without a toolchain. Returns a list of violations."""
    problems = []
    declared = len(_PACKAGE.findall(text))
    urls = _PACKAGE_URL.findall(text)
    trait_urls = sorted(entry[0] for entry in TRAIT_PACKAGES.values())
    if (declared != len(urls) or not urls or urls[0] != ALLOWED_URL or len(set(urls)) != len(urls)
            or not set(urls[1:]) <= set(trait_urls)):
        problems.append(f'Root dependencies must be exactly {ALLOWED_URL}, optionally with {trait_urls}; '
                        f'found {declared} package(s): {urls}')
    for name, package, _, trait in _PRODUCT.findall(text):
        identity = package.lower()
        if identity == ALLOWED_IDENTITY and name in ALLOWED_PRODUCTS | {SCHEMA_PRODUCT} and not trait:
            continue
        if identity in TRAIT_PACKAGES and name in TRAIT_PACKAGES[identity][1] and trait == TRAIT_PACKAGES[identity][3]:
            continue
        problems.append(f'Unexpected product dependency {(name, package)}'
                        + (f' with trait {trait}' if trait else ''))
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
    found = {}
    for dependency in dependencies:
        identity, url = _source_control_url(dependency)
        found[identity] = url
    allowed = {ALLOWED_IDENTITY: ALLOWED_URL, **{key: value[0] for key, value in TRAIT_PACKAGES.items()}}
    if found.get(ALLOWED_IDENTITY) != ALLOWED_URL:
        problems.append(f'Expected the package dependency {ALLOWED_IDENTITY} at {ALLOWED_URL}')
    jekyll = set(JEKYLL_PACKAGES)
    if (not set(found) <= set(allowed) or (set(found) & jekyll and not jekyll <= set(found))
            or len(found) != len(dependencies)):
        problems.append(f'Unexpected package dependencies {sorted(map(str, found))}')
    for identity, url in found.items():
        if identity in allowed and url != allowed[identity]:
            problems.append(f'Unexpected package dependency {identity} at {url}')
    for target in manifest.get('targets', []):
        for dependency in target.get('dependencies', []):
            product = dependency.get('product')
            if not product:
                continue
            name, identity = product[0], (product[1] or '').lower()
            traits = (product[3] or {}).get('traits') if len(product) > 3 else None
            if identity == ALLOWED_IDENTITY and name in ALLOWED_PRODUCTS and not traits:
                continue
            if (identity == ALLOWED_IDENTITY and name == SCHEMA_PRODUCT and not traits
                    and target.get('name') == SCHEMA_TARGET):
                continue
            if (identity in TRAIT_PACKAGES and name in TRAIT_PACKAGES[identity][1]
                    and target.get('name') in TRAIT_PACKAGES[identity][2] and traits == [TRAIT_PACKAGES[identity][3]]):
                continue
            problems.append(f'Target {target.get("name")} uses unexpected product {product[:2]}')
    return problems


def check_pins(resolved, own_revision=None, own_version=None, allow_traits=False):
    """Check a `Package.resolved`. Returns (problems, Swift-JSON pin or None).

    A consumer of `Liquid` must not resolve the trait packages (Jekyll, Macros); the
    repository's own file may pin them (`allow_traits`) so that trait builds are reproducible.
    """
    problems, json_pin = [], None
    for pin in resolved.get('pins', []):
        identity = pin.get('identity')
        if identity == OWN_IDENTITY:
            if own_revision and pin.get('state') != {'revision': own_revision, 'version': own_version}:
                problems.append('Swift-Liquid resolved an unexpected revision')
        elif identity == ALLOWED_IDENTITY and pin.get('location') == ALLOWED_URL:
            json_pin = pin
        elif allow_traits and identity in TRAIT_PACKAGES and pin.get('location') == TRAIT_PACKAGES[identity][0]:
            continue
        else:
            problems.append(f'Unexpected resolved package {identity}')
    return problems, json_pin


def _self_test():
    good = ('dependencies: [.package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: "1.14.0")],\n'
            '.target(name: "Liquid", dependencies: [.product(name: "JSON", package: "swift-json")])')
    assert check_manifest_source(good) == []
    second_package = good.replace('],\n', ', .package(url: "https://example.com/Other.git", from: "1.0.0")],\n', 1)
    assert check_manifest_source(second_package), 'A planted second package must fail'
    schema = good.replace('package: "swift-json")', 'package: "swift-json"), '
                          '.product(name: "JSONSchema", package: "swift-json")')
    assert check_manifest_source(schema) == []
    second_product = good.replace('package: "swift-json")', 'package: "swift-json"), '
                                  '.product(name: "JSONPatch", package: "swift-json")')
    assert check_manifest_source(second_product), 'A planted other Swift-JSON product must fail'
    assert check_manifest_source('dependencies: [],'), 'An empty graph must fail for the 4.x root'
    dumped = {'dependencies': [{'sourceControl': [{'identity': 'swift-json',
              'location': {'remote': [{'urlString': ALLOWED_URL}]}}]}],
              'targets': [{'name': 'Liquid', 'dependencies': [{'product': ['JSON', 'swift-json', None, None]}]}]}
    assert check_dumped_manifest(dumped, True) == []
    assert check_dumped_manifest({'dependencies': [], 'targets': []}, False) == []
    assert check_dumped_manifest({'dependencies': [], 'targets': []}, True)
    extra = {**dumped, 'targets': dumped['targets'] + [
        {'name': 'LiquidCLI', 'dependencies': [{'product': ['JSONSchema', 'swift-json', None, None]}]}]}
    assert check_dumped_manifest(extra, True), 'JSONSchema outside the Liquid target must fail'
    with_schema = {**dumped, 'targets': [{'name': 'Liquid', 'dependencies': [
        {'product': ['JSON', 'swift-json', None, None]}, {'product': ['JSONSchema', 'swift-json', None, None]}]}]}
    assert check_dumped_manifest(with_schema, True) == []
    other = {'pins': [{'identity': 'swift-collections', 'location': 'https://example.com/x.git', 'state': {}}]}
    assert check_pins(other)[0], 'A resolved second package must fail'
    jekyll = ('dependencies: [.package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: "1.14.0"),\n'
              '.package(url: "https://github.com/ThorFuchs/Swift-GFM.git", from: "1.4.0"),\n'
              '.package(url: "https://github.com/ThorFuchs/Swift-Highlight.git", from: "1.16.0")],\n'
              '.target(name: "Liquid", dependencies: [.product(name: "JSON", package: "swift-json")]),\n'
              '.target(name: "LiquidJekyll", dependencies: ["Liquid",\n'
              '.product(name: "SwiftGFM", package: "swift-gfm", condition: .when(traits: ["Jekyll"])),\n'
              '.product(name: "SwiftHighlight", package: "swift-highlight", condition: .when(traits: ["Jekyll"]))])')
    assert check_manifest_source(jekyll) == []
    assert check_manifest_source(jekyll.replace(', condition: .when(traits: ["Jekyll"])', '', 1)), \
        'A Jekyll product without the trait must fail'
    assert check_manifest_source(jekyll.replace('"SwiftHighlight", package', '"SwiftHighlightHTML", package')), \
        'Another Swift-Highlight product must fail'
    gfm = {'sourceControl': [{'identity': 'swift-gfm', 'location': {'remote': [{'urlString': JEKYLL_PACKAGES['swift-gfm'][0]}]}}]}
    highlight = {'sourceControl': [{'identity': 'swift-highlight',
                 'location': {'remote': [{'urlString': JEKYLL_PACKAGES['swift-highlight'][0]}]}}]}
    condition = {'platformNames': [], 'traits': ['Jekyll']}
    dumped_jekyll = {'dependencies': dumped['dependencies'] + [gfm, highlight], 'targets': dumped['targets'] + [
        {'name': 'LiquidJekyll', 'dependencies': [{'product': ['SwiftGFM', 'swift-gfm', None, condition]},
                                                  {'product': ['SwiftHighlight', 'swift-highlight', None, condition]}]}]}
    assert check_dumped_manifest(dumped_jekyll, True) == []
    leaked = {**dumped_jekyll, 'targets': dumped_jekyll['targets'] + [
        {'name': 'Liquid', 'dependencies': [{'product': ['SwiftGFM', 'swift-gfm', None, None]}]}]}
    assert check_dumped_manifest(leaked, True), 'Swift-GFM in the core target must fail'
    jekyll_pin = {'pins': [{'identity': 'swift-gfm', 'location': JEKYLL_PACKAGES['swift-gfm'][0], 'state': {}}]}
    assert check_pins(jekyll_pin)[0], 'A Liquid consumer must not resolve Swift-GFM'
    assert not check_pins(jekyll_pin, allow_traits=True)[0]
    macros = (jekyll.replace('from: "1.16.0")],', 'from: "1.16.0"),\n'
                             '.package(url: "https://github.com/swiftlang/swift-syntax.git", "602.0.0"..<"605.0.0")],')
              + ',\n.macro(name: "LiquidMacroPlugin", dependencies: [\n'
              '.product(name: "SwiftSyntaxMacros", package: "swift-syntax", condition: .when(traits: ["Macros"]))])')
    assert check_manifest_source(macros) == []
    assert check_manifest_source(macros.replace('traits: ["Macros"]', 'traits: ["Jekyll"]')), \
        'swift-syntax under another trait must fail'
    assert check_manifest_source(macros.replace(', condition: .when(traits: ["Macros"])', '', 2)), \
        'swift-syntax without the trait must fail'
    syntax = {'sourceControl': [{'identity': 'swift-syntax',
              'location': {'remote': [{'urlString': MACRO_PACKAGES['swift-syntax'][0]}]}}]}
    macro_condition = {'platformNames': [], 'traits': ['Macros']}
    dumped_macros = {'dependencies': dumped_jekyll['dependencies'] + [syntax], 'targets': dumped_jekyll['targets'] + [
        {'name': 'LiquidMacroPlugin', 'dependencies': [{'product': ['SwiftSyntaxMacros', 'swift-syntax', None, macro_condition]}]}]}
    assert check_dumped_manifest(dumped_macros, True) == []
    macro_leak = {**dumped_macros, 'targets': dumped_macros['targets'] + [
        {'name': 'Liquid', 'dependencies': [{'product': ['SwiftSyntaxMacros', 'swift-syntax', None, macro_condition]}]}]}
    assert check_dumped_manifest(macro_leak, True), 'swift-syntax in the core target must fail'
    syntax_pin = {'pins': [{'identity': 'swift-syntax', 'location': MACRO_PACKAGES['swift-syntax'][0], 'state': {}}]}
    assert check_pins(syntax_pin)[0], 'A Liquid consumer must not resolve swift-syntax'
    assert not check_pins(syntax_pin, allow_traits=True)[0]


_self_test()
