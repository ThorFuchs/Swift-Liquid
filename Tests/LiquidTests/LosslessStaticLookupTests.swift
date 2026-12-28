// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

private actor LookupCalls {
    private(set) var keys: [String] = []
    func hit(_ id: String) { keys.append(id) }
}

@Suite("Lossless static lookup")
struct LosslessStaticLookupTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func numericStringsKeepTheirExactKeySpelling(mode: LiquidSyntaxMode) async throws {
        let keys = ["0", "1", "01", "001", "+1", "-1", "-0",
                    "9223372036854775807", "9223372036854775808", "-9223372036854775809"]
        let obj = LiquidObject(keys.map { .init($0, .string("key-" + $0)) })
        let context: LiquidObject = ["obj": .object(obj), "array": ["first", "second"],
            "scalar": 7, "self": .object(obj), "tree": ["01": ["-0": "nested"]],
            "exact": ["": "empty", "a.b": "dot", "é": "accent"]]
        let engine = LiquidEngine()
        for key in keys {
            let input = LiquidObject(context.entries + [.init("selected", .string(key))])
            let source = "{{ obj['\(key)'] }}|{{ obj[selected] }}|{{ self['\(key)'] }}|[{{ array['\(key)'] }}]|[{{ scalar['\(key)'] }}]"
            let parsed = try LiquidTemplate(source, syntaxMode: mode)
            let expected = "key-\(key)|key-\(key)|key-\(key)|[]|[]"
            let rendered = try await engine.renderWithDiagnostics(parsed, context: input)
            #expect(rendered.output == expected, "\(key)")
            #expect(rendered.diagnostics.isEmpty)
        }
        let source = "{{ array[0] }}|[{{ array['0'] }}]|{{ array[0] }}|[{{ array['+1'] }}]|{{ array[-1] }}|[{{ obj['02'] }}]|{{ tree['01']['-0'] }}"
        let result = try await engine.render(template: source, context: context, syntaxMode: mode)
        #expect(result == "first|[]|first|[]|second|[]|nested")
        let literal = try LiquidTemplate("{{ obj['01'] }}", syntaxMode: mode)
        let computed = try LiquidTemplate("{{ obj[selected] }}", syntaxMode: mode)
        let scope = LiquidObject(context.entries + [.init("selected", "01")])
        let a = try await engine.renderWithMetrics(literal, context: scope)
        let b = try await engine.renderWithMetrics(computed, context: scope)
        #expect(a.output == "key-01" && a.output == b.output)
        #expect(a.metrics.renderSteps + 1 == b.metrics.renderSteps)
        let conservation = "{{ exact[''] }}|{{ exact['a.b'] }}|{{ exact['é'] }}|{{ array.size }}|[{{ array['size'] }}]"
        #expect(try await engine.render(template: conservation, context: context, syntaxMode: mode) == "empty|dot|accent|2|[]")
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func numericKeysPreserveExplicitHostDispatch(mode: LiquidSyntaxMode) async throws {
        let calls = LookupCalls()
        let host = LiquidHostObject("h", indexer: LiquidHostIndexer { key in
            switch key {
            case .string("01"): await calls.hit("string-01"); return "literal"
            case .integer(1): await calls.hit("integer-1"); return "index"
            default: await calls.hit("unexpected"); return nil
            }
        })
        let template = try LiquidTemplate("{{ h['01'] }}|{{ h[1] }}|{{ h[key] }}", syntaxMode: mode)
        let result = try await LiquidEngine().renderWithDiagnostics(template, context: ["key": "01"], hostObjects: [host])
        #expect(result.output == "literal|index|literal")
        #expect(result.diagnostics.isEmpty)
        #expect(await calls.keys == ["string-01", "integer-1", "string-01"])
    }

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
        } catch let liquidError as LiquidError where liquidError.code == .limitExceeded { let name = liquidError.message;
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
            throw LiquidCallbackFailure("empty key failed")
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

    // Dotted paths are resolved straight from the expression tree. A registered
    // host object switches the renderer to the string-keyed path, so both
    // routes must agree on every path shape, including Ruby's one-step
    // first/last rules for objects, strings and loop records.
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func dottedPathsMatchTheStringKeyedRoute(mode: LiquidSyntaxMode) async throws {
        let context: LiquidObject = [
            "post": ["title": "T", "tags": ["swift", "linux"], "first": "own-first", "meta": ["a": ["b": "deep"]]],
            "pair": ["k1": "v1", "k2": "v2"],
            "word": "héllo",
            "rows": [["id": 1, "cells": [10, 20]], ["id": 2, "cells": [30]]],
            "items": ["x", "y", "z"],
        ]
        let source = """
            {{ post.title }}|{{ post.first }}|{{ post.tags.first }}|{{ post.tags.last }}|{{ post.tags.size }}|\
            {{ post.meta.a.b }}|{{ post.missing.a }}|{{ pair.first }}|{{ pair.last }}|{{ pair.size }}|\
            {{ word.first }}|{{ word.last }}|{{ word.size }}|{{ items[1] }}|{{ items[2] }}|{{ rows.first.cells.last }}|\
            {% for row in rows %}{{ forloop.index }}{{ forloop.first }}{{ forloop.last }}{{ row.id }}{{ row.cells.size }};{% endfor %}|\
            {% assign local = post %}{{ local.tags.first | upcase }}|{{ self.post.title }}|{{ nothing.at.all }}
            """
        let template = try LiquidTemplate(source, syntaxMode: mode)
        let engine = LiquidEngine()
        let direct = try await engine.render(template, context: context)
        let unrelated = LiquidHostObject("unrelated", properties: [])
        let stringKeyed = try await engine.render(template, context: context, hostObjects: [unrelated])
        #expect(direct == stringKeyed)
        #expect(direct == "T|own-first|swift|linux|2|deep||k1v1||2|h|o|5|y|z|20|1truefalse12;2falsetrue21;|SWIFT|T|")
    }
}
