#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Negative regressions for documentation, published API and site admission."""
import copy
import json
from pathlib import Path
import tempfile
import unittest
from documentation_catalog import api_diff, canonical_identifier, same_declaration, public_symbols, verify_comments, verify_public_baseline, readme_examples
from build_documentation_site import (Landing, SiteError, label_context, render_template, verify_labels, verify_site,
                                      verify_docc_routes, prepare_navigation_index)
from build_release_documentation import resolve_release
from documentation_gallery import GalleryError, compare, snippets
import documentation_corrections as corrections
from ci import ROOT
import hashlib
import subprocess


def symbol():
    return {'identifier': {'precise': 'example'}, 'pathComponents': ['Example', 'init(value:)'],
            'docComment': {'lines': [{'text': 'Creates an example.'}, {'text': '- Parameter value: Input value.'}]},
            'functionSignature': {'parameters': [{'name': 'value'}]},
            'declarationFragments': [{'spelling': 'init(value: Int)'}]}


class DocumentationContractTests(unittest.TestCase):
    def test_missing_summary_or_named_parameter_cannot_pass(self):
        self.assertEqual(verify_comments([symbol()])['errors'], [])
        for lines in [[], [{'text': '- Parameter value: Input value.'}], [{'text': 'Creates an example.'}]]:
            changed = symbol(); changed['docComment']['lines'] = lines
            self.assertTrue(verify_comments([changed])['errors'])

    def test_synthesis_does_not_disguise_an_empty_or_foreign_graph(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve(); graph = root/'graph.json'
            source = root/'Sources/Liquid/Example.swift'; source.parent.mkdir(parents=True); source.write_text('')
            item = dict(symbol(), location={'uri': source.as_uri()}, kind={'identifier': 'swift.struct'}, accessLevel='public')
            data = {'module': {'name': 'Liquid'}, 'symbols': [item]}
            graph.write_text(json.dumps(data)); self.assertEqual(len(public_symbols(graph, root)), 1)
            for invalid in [{'module': {'name': 'Liquid'}, 'symbols': []},
                            {'module': {'name': 'Liquid'}, 'symbols': [symbol()]},
                            {'module': {'name': 'Other'}, 'symbols': [item]}]:
                graph.write_text(json.dumps(invalid))
                with self.assertRaises(ValueError): public_symbols(graph, root)
            item['location']['uri'] = (root.parent/'Foreign.swift').as_uri()
            graph.write_text(json.dumps(data))
            with self.assertRaises(ValueError): public_symbols(graph, root)

    def test_published_declarations_cannot_disappear_or_change(self):
        baseline = {'release': '1.3.0', 'commit': 'published', 'declarations': [
            {'identifier': 'example', 'path': ['Example'], 'declaration': 'init(value: Int)'}]}
        self.assertEqual(verify_public_baseline([symbol()], baseline)['errors'], [])
        self.assertTrue(verify_public_baseline([], baseline)['errors'])
        changed = symbol(); changed['declarationFragments'][0]['spelling'] = 'init(value: String)'
        self.assertTrue(verify_public_baseline([changed], baseline)['errors'])
        with self.assertRaises(ValueError): verify_public_baseline([], dict(baseline, declarations=[]))
        duplicate = copy.deepcopy(baseline); duplicate['declarations'] *= 2
        with self.assertRaises(ValueError): verify_public_baseline([symbol()], duplicate)

    def test_nonexhaustive_admits_only_the_unchanged_enum(self):
        published = 'enum LiquidSyntaxMode : String'
        self.assertTrue(same_declaration('x', published, '@nonexhaustive ' + published))
        self.assertTrue(same_declaration('x', published, '@nonexhaustive(warn) ' + published))
        self.assertFalse(same_declaration('x', published, '@nonexhaustive enum LiquidSyntaxMode : Int'))
        self.assertFalse(same_declaration('x', 'struct S', '@nonexhaustive struct S'))

    def test_reviewed_removal_admits_only_its_exact_declaration(self):
        baseline = {'release': '4.0.0', 'commit': 'published', 'declarations': [
            {'identifier': 'example', 'path': ['Example'], 'declaration': 'init(value: Int)'}]}
        removal = {'example': {'identifier': 'example', 'path': ['Example'], 'declaration': 'init(value: Int)', 'issue': '#97'}}
        report = verify_public_baseline([], baseline, removal)
        self.assertEqual(report['errors'], []); self.assertEqual(report['reviewedRemovals'], ['Example: init(value: Int)'])
        self.assertTrue(verify_public_baseline([symbol()], baseline, removal)['errors'])
        wrong = {'example': dict(removal['example'], declaration='init(value: String)')}
        self.assertTrue(verify_public_baseline([], baseline, wrong)['errors'])
        foreign = {'other': {'identifier': 'other', 'declaration': 'init(value: Int)', 'issue': '#97'}}
        self.assertTrue(verify_public_baseline([symbol()], baseline, foreign)['errors'])
        historical = {'release': '3.0.0', 'commit': 'published', 'declarations': baseline['declarations']}
        self.assertTrue(api_diff([], historical, {})['errors'])
        self.assertEqual(api_diff([], historical, {}, removal)['errors'], [])
        self.assertEqual(api_diff([], historical, {}, removal)['deprecations'], [])
        deprecated = {'example': dict(removal['example'], deprecatedIn='4.0', replacement='init(other:)')}
        self.assertEqual(api_diff([], historical, {}, deprecated)['deprecations'],
                         [{'path': 'Example', 'declaration': 'init(value: Int)', 'renamed': 'init(other:)'}])

    def test_reviewed_break_admits_only_its_exact_replacement(self):
        historical = {'release': '3.0.0', 'commit': 'published', 'declarations': [
            {'identifier': 'old', 'path': ['Example', 'integer(_:)'], 'declaration': 'case integer(Int)'}]}
        reviewed = {'old': {'declaration': 'case integer(Int)', 'replacement': 'new',
                            'replacementDeclaration': 'case integer(Int64)', 'decision': 'ADR'}}
        item = symbol(); item['identifier']['precise'] = 'new'
        item['declarationFragments'][0]['spelling'] = 'case integer(Int64)'
        report = api_diff([item], historical, reviewed)
        self.assertEqual(report['errors'], []); self.assertEqual(len(report['breaks']), 1)
        self.assertEqual(report['additions'], [])
        self.assertTrue(api_diff([item], historical, {})['errors'])
        self.assertTrue(api_diff([], historical, reviewed)['errors'])
        wrong = copy.deepcopy(item); wrong['declarationFragments'][0]['spelling'] = 'case integer(Int32)'
        self.assertTrue(api_diff([wrong], historical, reviewed)['errors'])
        retained = symbol(); retained['identifier']['precise'] = 'old'
        retained['declarationFragments'][0]['spelling'] = 'case integer(Int)'
        self.assertTrue(api_diff([retained, item], historical, reviewed)['errors'])
        foreign = {'absent': dict(reviewed['old'])}
        self.assertTrue(api_diff([item, retained], historical, foreign)['errors'])
        mismatched = copy.deepcopy(reviewed); mismatched['old']['declaration'] = 'case integer(UInt)'
        self.assertTrue(api_diff([item], historical, mismatched)['errors'])

    def test_api_diff_lists_additions_and_deprecations(self):
        historical = {'release': '3.0.0', 'commit': 'published', 'declarations': [
            {'identifier': 'example', 'path': ['Example', 'init(value:)'], 'declaration': 'init(value: Int)'}]}
        added = symbol(); added['identifier']['precise'] = 'added'; added['pathComponents'] = ['Example', 'init(text:)']
        added['declarationFragments'][0]['spelling'] = 'init(text: String)'
        deprecated = symbol(); deprecated['availability'] = [{'domain': '*', 'isUnconditionallyDeprecated': True, 'renamed': 'init(text:)'}]
        report = api_diff([deprecated, added], historical, {})
        self.assertEqual(report['errors'], [])
        self.assertEqual([a['path'] for a in report['additions']], ['Example.init(text:)'])
        self.assertEqual([(d['path'], d['renamed']) for d in report['deprecations']], [('Example.init(value:)', 'init(text:)')])
        # A declaration that 4.0 added and 5.0 removed stays in the frozen 4.0 additions.
        gone = {'gone': {'identifier': 'gone', 'path': ['Example', 'old'], 'declaration': 'var old: Int', 'deprecatedIn': None}}
        report = api_diff([deprecated, added], historical, {}, removed=gone)
        self.assertEqual([a['path'] for a in report['additions']], ['Example.init(text:)', 'Example.old'])

    def test_linux_date_mangling_matches_the_published_spelling(self):
        linux = 's:6Liquid0A6EngineV13referenceTime20FoundationEssentials4DateVSgvp'
        self.assertEqual(canonical_identifier(linux), 's:6Liquid0A6EngineV13referenceTime10Foundation4DateVSgvp')
        self.assertEqual(canonical_identifier('s:6Liquid0A5ValueO'), 's:6Liquid0A5ValueO')

    def test_observed_stored_limit_requires_the_exact_public_accessors(self):
        ident = 's:6Liquid0A6LimitsV12nestingDepthSivp'
        baseline = {'release': '1.3.0', 'commit': 'published', 'declarations': [
            {'identifier': ident, 'path': ['LiquidLimits', 'nestingDepth'], 'declaration': 'var nestingDepth: Int'}]}
        item = symbol(); item['identifier']['precise'] = ident
        for declaration, accepted in [
            ('var nestingDepth: Int', True),
            ('var nestingDepth: Int { get set }', True),
            ('var nestingDepth: Int { get }', False),
            ('var nestingDepth: String { get set }', False),
            ('var other: Int { get set }', False),
        ]:
            item['declarationFragments'][0]['spelling'] = declaration
            self.assertEqual(not verify_public_baseline([item], baseline)['errors'], accepted)
        item['identifier']['precise'] = 'another-property'
        baseline['declarations'][0]['identifier'] = 'another-property'
        item['declarationFragments'][0]['spelling'] = 'var nestingDepth: Int { get set }'
        self.assertTrue(verify_public_baseline([item], baseline)['errors'])

    def test_readme_examples_retain_scopes_and_expected_output(self):
        text = '```swift\n.package(url: "example", from: "1.0.0")\n```\n```swift\n.product(name: "Liquid")\n```\n```swift\nimport Liquid\nprint(42) // 42\n```'
        source, count, expected = readme_examples(text)
        self.assertIn('static func main() async throws', source)
        self.assertIn('do {', source); self.assertEqual(count, 1); self.assertEqual(expected, '42\n')
        for invalid in ['', text.replace(' // 42', ''), text.replace('```swift\n.package', '```text\n.package'),
                        text.replace('import Liquid\n', ''), text + '\n```swift\nimport Liquid\nlet unused = 1\n```']:
            with self.assertRaises(ValueError): readme_examples(invalid)

    def test_missing_routes_and_encoded_escapes_cannot_publish(self):
        with tempfile.TemporaryDirectory() as temporary:
            site = Path(temporary); (site/'guide').mkdir(); (site/'guide/index.html').write_text('<p>Guide</p>')
            index = site/'index.html'; index.write_text('<a href="/Swift-Liquid/guide/">Guide</a>')
            self.assertEqual(verify_site(site), 1)
            for link in ['/Swift-Liquid/missing/', '/wrong-base/guide/', '/Swift-Liquid/%2e%2e/outside.html']:
                index.write_text('<a href="'+link+'">Guide</a>')
                with self.assertRaises(ValueError): verify_site(site)
            index.write_text('<img src="missing.png">')
            with self.assertRaises(ValueError): verify_site(site)

    def test_source_links_and_private_markers_cannot_enter_site(self):
        with tempfile.TemporaryDirectory() as temporary:
            site = Path(temporary); index = site/'index.html'
            index.write_text('<p>/Users/thorfuchs/private-record</p>')
            with self.assertRaises(ValueError): verify_site(site)
            index.write_text('<p>Guide</p>'); (site/'linked').symlink_to(index)
            with self.assertRaises(ValueError): verify_site(site)

    def test_legacy_article_navigator_uses_the_compiler_index(self):
        with tempfile.TemporaryDirectory() as temporary:
            archive = Path(temporary); (archive/'index').mkdir()
            source = archive/'index/index.json'
            source.write_text('{"interfaceLanguages":{"swift":[{"title":"Liquid"}]}}')
            prepare_navigation_index(archive)
            self.assertEqual((archive/'index/documentation/index.json').read_bytes(), source.read_bytes())
            source.write_text('{"interfaceLanguages":{}}')
            with self.assertRaises(ValueError): prepare_navigation_index(archive)

    def test_client_rendered_reference_routes_need_html_and_page_data(self):
        with tempfile.TemporaryDirectory() as temporary:
            site = Path(temporary); (site/'index').mkdir()
            (site/'index/index.json').write_text('{"interfaceLanguages":{"swift":[]}}')
            data = site/'data/documentation/liquid.json'; data.parent.mkdir(parents=True)
            data.write_text('{"variants":[{"paths":["/documentation/liquid"]}]}')
            with self.assertRaises(ValueError): verify_docc_routes(site)
            page = site/'documentation/liquid/index.html'; page.parent.mkdir(parents=True); page.write_text('Liquid')
            self.assertEqual(verify_docc_routes(site), 1)
            data.write_text('{"references":{"missing":{"url":"/documentation/liquid/missing"}}}')
            with self.assertRaises(ValueError): verify_docc_routes(site)
            data.write_text('{"variants":[{"paths":["/documentation/%2e%2e/%2e%2e/escape"]}]}')
            with self.assertRaises(ValueError): verify_docc_routes(site)

    def test_gallery_text_is_shown_as_text(self):
        landing = Landing.__new__(Landing); landing.ids = 0
        html = landing.code('<script>alert("x")</script> & Co', 'order.liquid', 'https://example.com/a"b', output=True, note='ok')
        self.assertNotIn('<script>', html); self.assertIn('&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; Co', html)
        self.assertIn('href="https://example.com/a&quot;b"', html)

    def test_output_drift_and_missing_expectations_fail(self):
        with tempfile.TemporaryDirectory() as temporary:
            expected = Path(temporary); (expected/'order.txt').write_text('Hello, Ada &amp; Co\n')
            compare('example', 'order', 'Hello, Ada &amp; Co\n', expected)
            for actual in ['Hello, Ada & Co\n', 'Hello, Ada &amp; Co', '']:
                with self.assertRaises(GalleryError): compare('example', 'order', actual, expected)
            with self.assertRaises(GalleryError): compare('cli', 'render', 'x', expected)

    def test_snippets_are_exact_and_balanced(self):
        source = 'import Liquid\n// site:begin a\n    let x = 1\n        print(x)\n// site:end a\n'
        self.assertEqual(snippets(source), {'a': 'let x = 1\n    print(x)'})
        for invalid in [source.replace('// site:end a\n', ''), source + '// site:begin a\nx\n// site:end a\n',
                        source + '// site:end b\n']:
            with self.assertRaises(GalleryError): snippets(invalid)

    def test_template_values_and_blocks_must_resolve(self):
        page = '<!-- if:release -->R<!-- endif:release --><!-- if:preview -->P<!-- endif:preview -->{{version}}'
        self.assertEqual(render_template(page, {'preview'}, lambda key: '4.0.2'), 'P4.0.2')
        def unknown(key): raise SiteError(key)
        with self.assertRaises(SiteError): render_template('{{missing}}', set(), unknown)
        with self.assertRaises(SiteError): render_template('<!-- if:release -->R', set(), str)

    def labelled_site(self, root, info, meta=None, banner=True, header=None):
        meta = meta or {'version': info['packageVersion'], 'commit': info['sourceCommit'], 'tracks': info['documentationTracks']}
        tags = ''.join(f'<meta name="swift-liquid-docs:{k}" content="{v}">' for k, v in meta.items())
        (root/'index.html').write_text(tags + ('<div class="preview-banner"></div>' if banner else ''))
        (root/'build-info.json').write_text(json.dumps(info))
        page = root/'documentation/liquid/index.html'; page.parent.mkdir(parents=True, exist_ok=True)
        marker = header or (info['packageVersion'], info['sourceCommit'])
        page.write_text(f'<span data-swift-liquid-docs-version="{marker[0]}" data-swift-liquid-docs-commit="{marker[1]}"></span>')

    def test_stale_or_mismatched_labels_cannot_publish(self):
        main = {'documentationTracks': 'main', 'sourceCommit': 'a' * 40, 'packageVersion': '4.0.2', 'sourceState': 'clean'}
        release = dict(main, documentationTracks='release', releaseTag='4.0.2')
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.labelled_site(root, main); verify_labels(root)
            self.labelled_site(root, release, banner=False); verify_labels(root)
            for args in [(main, {'version': '4.0.1', 'commit': 'a' * 40, 'tracks': 'main'}),
                         (main, {'version': '4.0.2', 'commit': 'b' * 40, 'tracks': 'main'}),
                         (main, {'version': '4.0.2', 'commit': 'a' * 40, 'tracks': 'release'})]:
                self.labelled_site(root, *args)
                with self.assertRaises(SiteError): verify_labels(root)
            self.labelled_site(root, main, banner=False)
            with self.assertRaises(SiteError): verify_labels(root)
            self.labelled_site(root, release, banner=True)
            with self.assertRaises(SiteError): verify_labels(root)
            self.labelled_site(root, dict(main, releaseTag='4.0.2'))
            with self.assertRaises(SiteError): verify_labels(root)
            self.labelled_site(root, dict(release, releaseTag='4.0.1'), banner=False)
            with self.assertRaises(SiteError): verify_labels(root)
            self.labelled_site(root, main, header=('4.0.1', 'a' * 40))
            with self.assertRaises(SiteError): verify_labels(root)

    def test_only_a_clean_tagged_source_is_labelled_a_release(self):
        clean = {'commit': 'a' * 40, 'head': 'a' * 40, 'clean': True}
        dirty = {'commit': None, 'head': 'a' * 40, 'clean': False}
        release = {'tag': '4.0.2', 'commit': 'a' * 40, 'date': '2026-12-21T19:45:00+01:00'}
        self.assertEqual(label_context('release', '4.0.2', clean, clean, release)['tracks'], 'release')
        for args in [('release', '4.0.2', clean, clean, dict(release, commit='b' * 40)),
                     ('release', '4.0.1', clean, clean, release), ('release', '4.0.2', dirty, clean, release),
                     ('release', '4.0.2', clean, dirty, release), ('release', '4.0.2', clean, clean, None),
                     ('preview', '4.0.2', clean, clean, None)]:
            with self.assertRaises(SiteError): label_context(*args)
        main = label_context('main', '4.0.2', clean, dirty)
        self.assertEqual((main['tracks'], main['version'], main['flags']), ('main', 'main', ['preview']))
        self.assertIn('Local preview', label_context('main', '4.0.2', dirty, dirty)['doccLabel'])

    def test_release_resolution_refuses_prereleases_and_older_tags(self):
        for tag, tags in [('4.0.2-beta.1', ['4.0.2-beta.1']), ('4.0.1', ['4.0.1', '4.0.2']), ('4.0.3', ['4.0.2'])]:
            with self.assertRaises(SiteError): resolve_release(tag, tags=tags)



class DocumentationCorrectionTests(unittest.TestCase):
    ORIGINAL = b'select [3.0.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.0) and add\n3.0.0 declares macOS 14.\nThe site tracks development on `main`. Each\n'

    def entry(self, **changes):
        corrected = self.ORIGINAL.replace(b'tag/3.0.0) ', b'tag/4.0.2) ').replace(b'[3.0.0]', b'[4.0.2]').replace(
            b'The site tracks development on `main`. Each', b'This site documents release 4.0.2. Each')
        entry = {'id': 'specimen', 'releases': ['4.0.2'], 'path': corrections.CATALOG + 'GettingStarted.md',
                 'originalSHA256': hashlib.sha256(self.ORIGINAL).hexdigest(),
                 'correctedSHA256': hashlib.sha256(corrected).hexdigest(), 'reason': 'specimen',
                 'replacements': [{'find': '[3.0.0](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.0)',
                                   'replace': '[4.0.2](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.2)'},
                                  {'find': 'The site tracks development on `main`. Each',
                                   'replace': 'This site documents release 4.0.2. Each'}]}
        return {**entry, **changes}

    def config(self, *entries):
        return {'schemaVersion': 1, 'about': 'specimen', 'corrections': list(entries)}

    def test_reviewed_corrections_file_is_valid_and_versioned(self):
        config = corrections.load(ROOT)
        self.assertEqual([entry['id'] for entry in corrections.expected(config, '4.0.2')],
                         ['getting-started-install-version-4.0.2'])
        self.assertEqual(corrections.expected(config, '4.0.3'), [])
        self.assertEqual(corrections.expected(config, '4.0.1'), [])

    def test_reviewed_correction_reproduces_its_result_from_the_tag(self):
        entry = corrections.expected(corrections.load(ROOT), '4.0.2')[0]
        full = next(e for e in corrections.load(ROOT)['corrections'] if e['id'] == entry['id'])
        shown = subprocess.run(['git', 'show', 'refs/tags/4.0.2:' + full['path']], cwd=ROOT, capture_output=True)
        if shown.returncode:
            self.skipTest('Tag 4.0.2 is not fetched here; the release-docs lane applies it for real')
        body = corrections.correct(full, shown.stdout)
        text = body.decode()
        self.assertIn('select [4.0.2](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.2)', text)
        self.assertNotIn('tracks development on', text)
        # Historical statements about 3.0.0 stay as tagged.
        self.assertIn('3.0.0 declares macOS 14', text)
        self.assertEqual(text.count('3.0.0'), shown.stdout.decode().count('3.0.0') - 2)

    def test_copy_is_corrected_and_tagged_source_is_untouched(self):
        with tempfile.TemporaryDirectory() as temporary:
            source, catalog = Path(temporary) / 'source', Path(temporary) / 'catalog'
            article = source / corrections.CATALOG / 'GettingStarted.md'
            article.parent.mkdir(parents=True); article.write_bytes(self.ORIGINAL)
            catalog.mkdir(); (catalog / 'GettingStarted.md').write_bytes(self.ORIGINAL)
            records = corrections.apply(self.config(self.entry()), '4.0.2', source, catalog)
            self.assertEqual([r['id'] for r in records], ['specimen'])
            self.assertEqual(article.read_bytes(), self.ORIGINAL)
            corrections.verify_quick_start((catalog / 'GettingStarted.md').read_bytes(), '4.0.2')
            (catalog / 'GettingStarted.md').write_bytes(self.ORIGINAL)
            self.assertEqual(corrections.apply(self.config(self.entry()), '4.0.3', source, catalog), [])
            self.assertEqual((catalog / 'GettingStarted.md').read_bytes(), self.ORIGINAL)

    def test_changed_original_ambiguous_or_unexpected_result_fails(self):
        corrections.correct(self.entry(), self.ORIGINAL)
        doubled = self.ORIGINAL + b'The site tracks development on `main`. Each\n'
        for entry, original in [
                (self.entry(), self.ORIGINAL + b'edited'),                                          # tag text differs
                (self.entry(originalSHA256=hashlib.sha256(doubled).hexdigest()), doubled),          # two matches
                (self.entry(correctedSHA256='0' * 64), self.ORIGINAL),                             # other result
                (self.entry(replacements=[{'find': 'absent', 'replace': 'x'}]), self.ORIGINAL)]:   # no match
            with self.subTest(original=original[-12:]), self.assertRaises(corrections.CorrectionError):
                corrections.correct(entry, original)

    def test_loose_or_unscoped_corrections_are_rejected(self):
        for change in [{'releases': []}, {'releases': ['main']}, {'releases': ['4.1.0-beta.1']},
                       {'path': 'Sources/Liquid/Engine.swift'}, {'path': corrections.CATALOG + '../../Package.md'},
                       {'path': 'README.md'}, {'originalSHA256': 'x'}, {'reason': ' '},
                       {'replacements': []}, {'replacements': [{'find': 'a', 'replace': 'a'}]},
                       {'extra': True}]:
            with self.subTest(change=change), self.assertRaises(corrections.CorrectionError):
                corrections.validate_config(self.config(self.entry(**change)))
        with self.assertRaises(corrections.CorrectionError):
            corrections.validate_config(self.config(self.entry(), self.entry()))

    def test_release_quick_start_guard(self):
        good = 'select https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.2 and add'
        corrections.verify_quick_start(good, '4.0.2')
        corrections.verify_quick_start('the https://github.com/ThorFuchs/Swift-Liquid/releases/latest', '4.0.3')
        for text in [good.replace('4.0.2', '3.0.0'), good + ' The site tracks development on `main`.',
                     'no release named', good + ' https://github.com/ThorFuchs/Swift-Liquid/releases/tag/4.0.1']:
            with self.subTest(text=text), self.assertRaises(corrections.CorrectionError):
                corrections.verify_quick_start(text, '4.0.2')

if __name__ == '__main__':
    unittest.main()
