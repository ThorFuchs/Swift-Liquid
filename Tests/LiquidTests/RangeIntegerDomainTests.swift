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
                } catch let liquidError as LiquidError where liquidError.code == .runtime { let message = liquidError.message;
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

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func preservesFallbackAndErrorPrecedence(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        for (text, expected) in [("1.25", "1..1"), ("-1.25", "-1..-1"),
                                 ("+", "0..0"), ("000001tail", "1..1")] {
            #expect(try await engine.render(template: "{{ (n..n) }}", context: ["n": .string(text)], syntaxMode: mode) == expected)
        }
        // An unavailable upper numeric value retains precedence over a bad lower endpoint.
        let context: LiquidObject = ["n": "-9223372036854775809", "upper": false]
        #expect(try await engine.render(template: "{{ (n..upper) }}", context: context, syntaxMode: mode) == "")
        let bounded = LiquidEngine(limits: .init(loopIterations: 2))
        await #expect(throws: LiquidError.self) {
            try await bounded.render(template: "{% for x in (1..3) %}{{ x }}{% endfor %}", syntaxMode: mode)
        }
    }

}
