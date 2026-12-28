// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

private actor RangeVisits {
    private(set) var count = 0
    func record() { count += 1 }
}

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
        for text in [" 9007199254740993", "9007199254740993x", "  -9007199254740993tail"] {
            let expected = text.contains("-") ? "-9007199254740993" : "9007199254740993"
            let rendered = try await engine.render(template: "{{ (n..n) }}", context: ["n": .string(text)], syntaxMode: mode)
            #expect(rendered == "\(expected)..\(expected)")
        }
        let nearMax = "{% for n in (9223372036854775806..9223372036854775807) %}{{ n }}|{% endfor %}"
        #expect(try await engine.render(template: nearMax, syntaxMode: mode) ==
                "9223372036854775806|9223372036854775807|")
    }
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func nullEndpointsCoerceToZero(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["lower": -2, "upper": 2, "none": nil, "box": ["value": nil]]
        let cases: [(String, String)] = [
            ("{{ (lower..missing) }}", "-2..0"),
            ("{{ (missing..upper) }}", "0..2"),
            ("{{ (missing..missing) }}", "0..0"),
            ("{{ (none..none) }}", "0..0"),
            ("{{ (box.value..upper) }}", "0..2"),
            ("{{ (upper..none) }}", "2..0"),
        ]
        for (source, expected) in cases {
            let result = try await engine.renderWithDiagnostics(
                LiquidTemplate(source, syntaxMode: mode), context: context
            )
            #expect(result.output == expected, "\(source) in \(mode)")
            #expect(result.diagnostics.isEmpty)
        }
        let loop = "{% for n in (lower..none) %}{{ n }}|{% endfor %}"
        #expect(try await engine.render(template: loop, context: context, syntaxMode: mode) == "-2|-1|0|")
        let singleton = "{% assign r = (missing..none) %}{{ r.first }}|{{ r.last }}|{{ r.size }}"
        #expect(try await engine.render(template: singleton, context: context, syntaxMode: mode) == "0|0|1")
        let visits = RangeVisits()
        let withFilter = try LiquidEngine(filters: [LiquidFilter("range_visit") { value, _, _ in
            await visits.record()
            return value
        }])
        let instrumented = "{% for n in (lower..none) %}{{ n | range_visit }}|{% endfor %}"
        #expect(try await withFilter.render(template: instrumented, context: context, syntaxMode: mode) == "-2|-1|0|")
        #expect(await visits.count == 3)
        let bounded = LiquidEngine(limits: .init(loopIterations: 2))
        await #expect(throws: LiquidError.self) {
            try await bounded.render(template: loop, context: context, syntaxMode: mode)
        }
        let failure = LiquidHostObject("host", properties: [LiquidHostProperty("end") {
            throw LiquidCallbackFailure("endpoint failure")
        }])
        let failing = try LiquidTemplate("{{ (lower..host.end) }}", syntaxMode: mode)
        await #expect(throws: LiquidError.self) {
            try await engine.render(failing, context: context, hostObjects: [failure])
        }
        let recovered = try await engine.renderWithDiagnostics(failing, context: context, hostObjects: [failure])
        #expect(recovered.diagnostics.map(\.message) == ["endpoint failure"])
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.render(template: loop, context: context, syntaxMode: mode)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

}
