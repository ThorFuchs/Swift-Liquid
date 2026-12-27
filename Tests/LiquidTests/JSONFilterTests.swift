// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Opt-in JSON filter")
struct JSONFilterTests {
    private let people: LiquidValue = .array([
        .object(["name": "Linus", "role": "dev", "age": 28]),
        .object(["name": "Ada", "score": 1.5, "tags": .array(["a/b", "é", "<x>"]), "none": .null]),
    ])

    @Test("Writes compact JSON in key order, as Jekyll's jsonify does")
    func compact() async throws {
        let engine = try LiquidEngine(filters: [.json(named: "jsonify")])
        #expect(try await engine.render(template: "{{ people.first | jsonify }}", context: ["people": people])
            == #"{"name":"Linus","role":"dev","age":28}"#)
        #expect(try await engine.render(template: "{{ people.last | jsonify }}", context: ["people": people])
            == #"{"name":"Ada","score":1.5,"tags":["a/b","é","<x>"],"none":null}"#)
        #expect(try await engine.render(template: "{{ 'say \"hi\"' | jsonify }}|{{ nothing | jsonify }}|{{ 3 | jsonify }}")
            == #""say \"hi\""|null|3"#)
    }

    @Test("Indentation, default name and argument checks")
    func options() async throws {
        let engine = try LiquidEngine(filters: [.json(indentation: 2)])
        #expect(try await engine.render(template: "{{ x | json }}", context: ["x": .object(["a": .array([1])])])
            == "{\n  \"a\": [\n    1\n  ]\n}")
        let result = try await engine.renderWithDiagnostics(template: "{{ 1 | json: 2 }}")
        #expect(result.diagnostics.first?.message.contains("expected at most 0 positional arguments") == true)
    }
}
