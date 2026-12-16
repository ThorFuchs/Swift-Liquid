// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

/// `escape`, `h` and `escape_once` escape on UTF-8 bytes like Shopify Liquid, so a
/// combining mark after a special character cannot keep that character raw.
struct EscapeCombiningMarkTests {
    @Test(arguments: ["escape", "h", "escape_once"])
    func combiningMarksDoNotShieldSpecialCharacters(filter: String) async throws {
        let value = "x\"\u{0301} a='\u{0301}' <\u{0301}b>\u{0301} &\u{0301}"
        let output = try await LiquidEngine().render(template: "{{ v | \(filter) }}", context: ["v": .string(value)])
        #expect(output == "x&quot;\u{0301} a=&#39;\u{0301}&#39; &lt;\u{0301}b&gt;\u{0301} &amp;\u{0301}")
    }

    @Test func escapeOnceKeepsShopifyEntitiesOnly() async throws {
        let output = try await LiquidEngine().render(
            template: "{{ '&foo; &#x41; &copy; &#65; &Abc; &a1; & <' | escape_once }}")
        #expect(output == "&foo; &amp;#x41; &copy; &#65; &Abc; &amp;a1; &amp; &lt;")
    }
}
