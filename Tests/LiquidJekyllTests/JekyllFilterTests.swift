// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Liquid
import Testing
@testable import LiquidJekyll

/// Filter outputs checked against Jekyll 4.4.1 (Ruby 3.3.6) for inputs the catalog
/// cannot write as Liquid 5 literals.
@Suite("Jekyll filters: direct cases")
struct JekyllFilterTests {
    func render(_ source: String, _ context: LiquidObject) async throws -> String {
        let profile = try LiquidJekyll.makeProfile()
        return try await LiquidEngine().render(try LiquidTemplate(source, extensionProfile: profile), context: context)
    }

    @Test func escapesMatchJekyll() async throws {
        let text: LiquidValue = "a b&c<d>\"e'/?é#%"
        let escaped = "%41%20%zz 100% ä"
        #expect(try await render("{{ s | xml_escape }}", ["s": text]) == "a b&amp;c&lt;d&gt;&quot;e&apos;/?é#%")
        #expect(try await render("{{ s | cgi_escape }}", ["s": text]) == "a+b%26c%3Cd%3E%22e%27%2F%3F%C3%A9%23%25")
        #expect(try await render("{{ s | uri_escape }}", ["s": text]) == "a%20b&c%3Cd%3E%22e'/?%C3%A9#%25")
        #expect(try await render("{{ s | inspect }}", ["s": text]) == "&quot;a b&amp;c&lt;d&gt;\\&quot;e&apos;/?é#%&quot;")
        #expect(try await render("{{ u | uri_escape }}", ["u": .string(escaped)]) == "A%20%25zz%20100%25%20%C3%A4")
        #expect(try await render("{{ u | cgi_escape }}", ["u": .string(escaped)]) == "%2541%2520%25zz+100%25+%C3%A4")
    }

    @Test func rubyFloatAndInspectForms() {
        #expect(RubyValues.float(1.5) == "1.5")
        #expect(RubyValues.float(2) == "2.0")
        #expect(RubyValues.float(1e16) == "1.0e+16")
        #expect(RubyValues.float(1.5e-5) == "1.5e-05")
        #expect(RubyValues.float(0.0001) == "0.0001")
        #expect(RubyValues.float(123456789012345.0) == "123456789012345.0")
        #expect(RubyValues.inspect("a\n\"#{x}") == "\"a\\n\\\"\\#{x}\"")
    }

    @Test func slugModes() {
        #expect(JekyllFilters.slug("-a-\n-b-", mode: "raw") == "a---b")
        #expect(JekyllFilters.slug("-a-\n-b-", mode: "pretty") == "a-b")
        #expect(JekyllFilters.slug("x-\n-y", mode: "cased") == "x-\n-y")
        #expect(JekyllFilters.slug("a.b c", mode: "pretty") == "a.b-c")
        #expect(JekyllFilters.slug("Hello_World 2", mode: "ascii") == "hello-world-2")
        #expect(JekyllFilters.slug("Ærøskøbing Ñandú", mode: "latin") == "aeroskobing-nandu")
        #expect(JekyllFilters.slug("日本 語", mode: "latin") == "")
    }
}
#endif
