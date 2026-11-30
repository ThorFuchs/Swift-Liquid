// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

@Suite("Range integer-text domain")
struct RangeIntegerDomainTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func rejectsOverflowingIntegerPrefixes(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        for text in ["-9223372036854775809", " -9223372036854775809tail",
                     "+9223372036854775808", "0009223372036854775808"] {
            for source in ["{{ (0..n) }}", "{{ (n..0) }}"] {
                do {
                    let rendered = try await engine.render(template: source, context: ["n": .string(text)], syntaxMode: mode)
                    Issue.record("Expected integer-domain error for \(text), got \(rendered)")
                } catch LiquidError.rendering(let message) {
                    #expect(message == "Range bound exceeds integer range")
                } catch {
                    Issue.record("Wrong error for \(text): \(error)")
                }
            }
        }
        let valid = "{{ (n..n) }}"
        for (text, expected) in [(" -9223372036854775808tail", "-9223372036854775808..-9223372036854775808"),
                                 ("+9223372036854775807tail", "9223372036854775807..9223372036854775807"),
                                 ("abc", "0..0")] {
            #expect(try await engine.render(template: valid, context: ["n": .string(text)], syntaxMode: mode) == expected)
        }
    }
}
