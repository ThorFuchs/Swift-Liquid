// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

@Suite("Exact range endpoints")
struct ExactRangeTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func integerEndpointsRetainPrecision(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let numbers = [
            "9007199254740991", "9007199254740992", "9007199254740993",
            "-9007199254740991", "-9007199254740992", "-9007199254740993",
            "9223372036854775807", "-9223372036854775808",
        ]
        for number in numbers {
            let source = "{{ (\(number)..\(number)) }}"
            let result = try await engine.renderWithDiagnostics(
                LiquidTemplate(source, syntaxMode: mode)
            )
            #expect(result.output == "\(number)..\(number)", "\(number) in \(mode)")
            #expect(result.diagnostics.isEmpty, "\(number) in \(mode)")
        }
        let context: LiquidObject = [
            "lower": .integer(9007199254740993),
            "bounds": ["upper": .integer(9007199254740993)],
            "wide": "9007199254740993",
        ]
        let computed = "{{ (lower..bounds.upper) }}|{{ (wide..wide) }}"
        #expect(try await engine.render(template: computed, context: context, syntaxMode: mode) ==
                "9007199254740993..9007199254740993|9007199254740993..9007199254740993")
        let nearMax = "{% for n in (9223372036854775806..9223372036854775807) %}{{ n }}|{% endfor %}"
        #expect(try await engine.render(template: nearMax, syntaxMode: mode) ==
                "9223372036854775806|9223372036854775807|")
    }
}
