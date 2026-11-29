// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private actor LookupCalls {
    private(set) var keys: [String] = []
    func hit(_ id: String) { keys.append(id) }
}

@Suite("Lossless static lookup")
struct LosslessStaticLookupTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func literalAndComputedEmptyKeysUseTheSameLookup(mode: LiquidSyntaxMode) async throws {
        let context: LiquidObject = [
            "": "scope", "key": "", "obj": ["": "stored", "other": "wrong"],
            "nested": ["": ["": ["leaf": "green"]], "leaf": "wrong"],
            "holder": ["child": ["": "terminal", "other": "wrong"]],
            "missing": ["other": "wrong"], "nullValue": ["": nil], "falseValue": ["": false],
            "array": ["x", "y"], "text": "str", "number": 5, "boolean": false,
            "exact": ["a.b": "dot", "é": "composed", "é": "decomposed"],
        ]
        let cases: [(String, String)] = [
            (#"{{ obj[''] }}|{{ obj[""] }}|{{ obj[key] }}"#, "stored|stored|stored"),
            (#"{{ nested[''][''].leaf }}|{{ nested[key][key].leaf }}|{{ holder.child[''] }}"#, "green|green|terminal"),
            (#"[{{ missing[''] }}]|[{{ missing[key] }}]|[{{ nullValue[''] }}]|[{{ nullValue[key] }}]|{{ falseValue[''] }}|{{ falseValue[key] }}"#, "[]|[]|[]|[]|false|false"),
            (#"[{{ array[''] }}]|[{{ text[''] }}]|[{{ number[''] }}]|[{{ boolean[''] }}]"#, "[]|[]|[]|[]"),
            (#"{{ array.size }}|[{{ array['size'] }}]|{{ array.first }}|[{{ array['first'] }}]|{{ array.last }}|[{{ array['last'] }}]"#, "2|[]|x|[]|y|[]"),
            (#"{{ exact['a.b'] }}|{{ exact['é'] }}|{{ exact['é'] }}|{{ array[0] }}"#, "dot|composed|decomposed|x"),
            (#"{{ self[''] }}|{{ self[key] }}"#, "scope|scope"),
            (#"{% assign v = obj[''] %}{{ v }}|{{ '>' | append: obj[''] }}|{{ obj[''] | upcase }}"#, "stored|>stored|STORED"),
            (#"{% if obj[''] == obj[key] %}equal{% endif %}|{% if nullValue[''] == nil %}nil{% endif %}|{% if falseValue[''] %}wrong{% else %}false{% endif %}"#, "equal|nil|false"),
        ]
        let engine = LiquidEngine()
        for (source, expected) in cases {
            let template = try LiquidTemplate(source, syntaxMode: mode)
            let result = try await engine.renderWithDiagnostics(template, context: context)
            #expect(Array(result.output.utf8) == Array(expected.utf8), "\(source)")
            #expect(result.diagnostics.isEmpty)
        }
        if mode != .strict2 {
            #expect(try await engine.render(template: "{{ [''] }}|{{ [key] }}", context: context, syntaxMode: mode) == "scope|scope")
        } else {
            #expect(throws: LiquidError.self) { try LiquidTemplate("{{ [''] }}", syntaxMode: mode) }
        }
        let template = try LiquidTemplate("{{ obj[''] }}", syntaxMode: mode)
        #expect(try engine.inspect(template).variableRoots == ["obj"])
        #expect(try engine.inspectDependencies(template, templates: [:]).edges.isEmpty)
        let literal = try await engine.renderWithMetrics(template, context: context)
        let computed = try await engine.renderWithMetrics(LiquidTemplate("{{ obj[key] }}", syntaxMode: mode), context: context)
        #expect(literal.output == computed.output)
        #expect(literal.metrics.renderSteps + 1 == computed.metrics.renderSteps)
        let steps = try #require(literal.metrics.renderSteps > 1 ? literal.metrics.renderSteps : nil)
        #expect(try await LiquidEngine(limits: .init(renderSteps: steps)).render(template, context: context) == "stored")
        do {
            _ = try await LiquidEngine(limits: .init(renderSteps: steps - 1)).render(template, context: context)
            Issue.record("Lookup succeeded after render-step exhaustion")
        } catch LiquidError.limitExceeded(let name) {
            #expect(name == "renderSteps")
        }
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func emptyKeysPreserveHostAdmissionAndErrors(mode: LiquidSyntaxMode) async throws {
        let calls = LookupCalls()
        let explicit = LiquidHostObject("explicit", properties: [LiquidHostProperty("visible") {
            await calls.hit("explicit.visible")
            return "visible"
        }])
        let indexed = LiquidHostObject("indexed", indexer: LiquidHostIndexer { key in
            await calls.hit(key == .string("") ? "indexed.empty" : "unexpected")
            return key == .string("") ? "index" : nil
        })
        let error = LiquidHostObject("failure", indexer: LiquidHostIndexer { key in
            await calls.hit(key == .string("") ? "failure.empty" : "unexpected")
            throw LiquidHostFailure("empty key failed")
        })
        let boxed = LiquidHostObject("boxed", stringValue: "box")
        let engine = LiquidEngine()
        let source = #"{{ explicit[''] }}|{{ explicit.visible }}|{{ indexed[''] }}|{{ indexed[key] }}|{{ boxed[''] }}"#
        let parsed = try LiquidTemplate(source, syntaxMode: mode)
        let result = try await engine.renderWithDiagnostics(parsed, context: ["key": ""], hostObjects: [explicit, indexed, boxed])
        #expect(result.output == "|visible|index|index|")
        #expect(result.diagnostics.isEmpty)
        #expect(await calls.keys == ["explicit.visible", "indexed.empty", "indexed.empty"])
        let failing = try LiquidTemplate("\n{{ failure[''] }}", syntaxMode: mode)
        let recovered = try await engine.renderWithDiagnostics(failing, hostObjects: [error])
        #expect(recovered.output == "\nLiquid error (line 2): empty key failed")
        #expect(recovered.diagnostics.count == 1)
        #expect(recovered.diagnostics.first?.line == 2)
        #expect(recovered.diagnostics.first?.message == "empty key failed")
        await #expect(throws: LiquidError.self) { try await engine.render(failing, hostObjects: [error]) }
        let invalid = LiquidHostObject("bad", properties: [LiquidHostProperty("") {
            await calls.hit("unexpected")
            return "unexpected"
        }])
        await #expect(throws: LiquidError.self) {
            try await engine.render(template: "{{ bad[''] }}", hostObjects: [invalid], syntaxMode: mode)
        }
        #expect(await calls.keys == ["explicit.visible", "indexed.empty", "indexed.empty", "failure.empty", "failure.empty"])
    }
}
