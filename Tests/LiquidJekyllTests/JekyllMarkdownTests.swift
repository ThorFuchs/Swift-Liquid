// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import Testing
@testable import LiquidJekyll

private struct MarkdownFixture: Decodable {
    struct Case: Decodable {
        let name: String
        let markdown: String
        let output: String
    }
    let cases: [Case]
}

private func loadMarkdownFixture() throws -> MarkdownFixture {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/markdownify-github-pages-233", withExtension: "json"))
    return try JSONDecoder().decode(MarkdownFixture.self, from: Data(contentsOf: url))
}

/// Removes Rouge class spans, so highlighted blocks compare by markup and text.
private func strippingSpans(_ html: String) -> String {
    html.replacingOccurrences(of: #"<span class="[a-z0-9]+">"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "</span>", with: "")
}

@Suite("markdownify against CommonMarkGhPages")
struct JekyllMarkdownTests {
    @Test func cmarkExamplesMatchGitHubPages() throws {
        let fixture = try loadMarkdownFixture()
        let renderer = JekyllMarkdown()
        var failures: [String] = []
        for entry in fixture.cases {
            let actual = try renderer.html(entry.markdown)
            let matches = entry.output.contains("highlighter-rouge")
                ? strippingSpans(actual) == strippingSpans(entry.output)
                : actual == entry.output
            if !matches { failures.append(entry.name) }
        }
        #expect(failures.isEmpty, "\(failures.count) of \(fixture.cases.count) differ: \(failures.prefix(40))")
        #expect(fixture.cases.count == 702)
    }

    /// The `markdownify/*` cases of the tag and filter catalog, rendered by GitHub Pages.
    @Test func catalogMarkdownCasesMatchGitHubPages() throws {
        struct Catalog: Decodable {
            struct Case: Decodable {
                struct Page: Decodable { let md: String? }
                let name: String
                let page: Page?
                let output: String?
            }
            let cases: [Case]
        }
        let url = try #require(Bundle.module.url(forResource: "Fixtures/github-pages-233", withExtension: "json"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        let cases = catalog.cases.filter { $0.name.hasPrefix("markdownify/") && $0.page?.md != nil }
        #expect(cases.count == 20)
        let renderer = JekyllMarkdown()
        for entry in cases {
            let expected = try #require(entry.output)
            let actual = try renderer.html(entry.page!.md!)
            if expected.contains("highlighter-rouge") {
                #expect(strippingSpans(actual) == strippingSpans(expected), "\(entry.name)")
            } else {
                #expect(actual == expected, "\(entry.name)")
            }
        }
    }

    @Test func highlightedFenceUsesRougeClasses() throws {
        let html = try JekyllMarkdown().html("```ruby\ndef foo(x) = 1 # hi\n```\n")
        #expect(html.hasPrefix(#"<div class="language-ruby highlighter-rouge"><div class="highlight"><pre class="highlight"><code><span class="k">def</span>"#))
        #expect(html.contains(#"<span class="c"># hi</span>"#))
    }

    @Test func languageRougeKnowsButSwiftHighlightDoesNotKeepsTheWrapper() throws {
        #expect(RougeLanguages.names.contains("abap"))
        let html = try JekyllMarkdown().html("```abap\nWRITE 'x'.\n```\n")
        #expect(html == "<div class=\"language-abap highlighter-rouge\"><div class=\"highlight\"><pre class=\"highlight\"><code>WRITE 'x'.\n</code></pre></div></div>\n")
    }

    @Test func languageNamesAreCaseSensitiveLikeRouge() throws {
        #expect(try JekyllMarkdown().html("```Ruby\nx\n```\n") == "<pre><code class=\"language-Ruby\">x\n</code></pre>")
    }
}
#endif
