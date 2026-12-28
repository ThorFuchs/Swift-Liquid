// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Independent liquid-spec regressions", .liquidTimeLimit(.minutes(1)))
struct LiquidSpecRegressionTests {
    @Test func finiteDoubleRenderingPreservesSignificantDigits() async throws {
        let engine = LiquidEngine()
        // Expected output verified against the pinned Shopify Ruby reference.
        let cases: [(Double, String)] = [
            (1.0000000000000002, "1.0000000000000002"),
            (-1.0000000000000002, "-1.0000000000000002"),
            (0.10000000000000002, "0.10000000000000002"),
            (7.8999999999999995, "7.8999999999999995"),
            (1.0000000000000004, "1.0000000000000004"),
            (1.000000000000001, "1.000000000000001"),
            (10000000000.000002, "10000000000.000002"),
            (5.0, "5.0"),
            (-0.0, "-0.0")
        ]
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for (value, expected) in cases {
                let context: LiquidObject = ["value": .number(value)]
                #expect(try await engine.render(template: "{{ value }}", context: context, syntaxMode: mode) == expected)
                let parsed = try LiquidTemplate("{{ value }}", syntaxMode: mode)
                #expect(try await engine.render(parsed, context: context) == expected)
                let recovered = try await engine.renderWithDiagnostics(parsed, context: context)
                #expect(recovered.output == expected && recovered.diagnostics.isEmpty)
            }
            #expect(try await engine.render(template: "{{ 1.0000000000000002 }}", syntaxMode: mode) == "1.0000000000000002")
            let arithmetic = [
                ("{{ 0.1 | plus: 0.2 }}", "0.3"),
                ("{{ 9.898 | plus: 0.642 }}", "10.54"),
                ("{{ 10.1 | minus: 2.2 }}", "7.9"),
                ("{{ '10.1' | minus: '2.2' }}", "7.9"),
                ("{{ 0.1 | times: 0.2 }}", "0.02"),
                ("{{ 10.1 | modulo: 7.0 }}", "3.1"),
                ("{{ -10.1 | modulo: 7.0 }}", "3.9"),
                ("{{ 10.1 | modulo: -7.0 }}", "-3.9"),
                ("{{ 0.3 | modulo: 0.1 }}", "0.0"),
                ("{{ 0.1 | modulo: -0.3 }}", "-0.2"),
                ("{{ -0.0 | times: 1.0 }}", "-0.0"),
                ("{{ -0.0 | modulo: 2.0 }}", "-0.0"),
                ("{{ 1.0000000000000002 | plus: 0.0 }}", "1.0000000000000002"),
                ("{{ 1.0000000000000002 | minus: 0.0 }}", "1.0000000000000002")
            ]
            for (source, expected) in arithmetic {
                #expect(try await engine.render(template: source, syntaxMode: mode) == expected)
            }
            #expect(try await engine.render(template: "{{ values | sum }}", context: ["values": [9.898, 0.642]], syntaxMode: mode) == "10.54")
            #expect(try await engine.render(template: "{{ values | sum }}", context: ["values": [1.0000000000000002]], syntaxMode: mode) == "1.0000000000000002")
        }
    }
    @Test func floatingZeroDivisionPreservesShopifySpecialValues() async throws {
        let engine = LiquidEngine()
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            let source = "{{ 10.0 | divided_by: 0.0 }}|{{ -10.0 | divided_by: 0.0 }}|{{ 0.0 | divided_by: 0.0 }}|{{ 10.0 | divided_by: 0.0 | plus: 1 }}"
            #expect(try await engine.render(template: source, syntaxMode: mode) == "Infinity|-Infinity|NaN|Infinity")
            #expect(try await engine.render(template: "{% assign v = 1.0 | divided_by: 0.0 %}{% if v > 1 %}yes{% endif %}", syntaxMode: mode) == "yes")
            await #expect(throws: LiquidError.self) { try await engine.render(template: "{{ 10 | divided_by: 0 }}", syntaxMode: mode) }
            await #expect(throws: LiquidError.self) { try await engine.render(template: "{{ value }}", context: ["value": .number(.infinity)], syntaxMode: mode) }
        }
    }
    @Test func laxConditionalParenthesesUseRubyFragmentSemantics() async throws {
        let engine = LiquidEngine()
        let cases: [(String, LiquidObject, String)] = [
            ("a == 'foo' or (b == 'bar' and c == 'baz') or false", ["b": "bar", "c": "baz"], "Y"),
            ("(true)", [:], "N"), ("(x)", ["x": 1], "Y"),
            ("(x == 1)", ["x": 1], "N"), ("(x == 1 )", ["x": 1], "Y"),
            ("true and (false or true)", [:], "N"), ("(1..2)", [:], "Y")
        ]
        for (condition, context, expected) in cases {
            let source = "{% if \(condition) %}Y{% else %}N{% endif %}"
            #expect(try await engine.render(template: source, context: context, syntaxMode: .lax) == expected, "\(condition)")
        }
        #expect(throws: LiquidError.self) {
            try LiquidTemplate("{% if (x == 1) %}Y{% endif %}", syntaxMode: .strict2)
        }
    }
    @Test func laxConditionalAmpersandsKeepRubyBooleanBoundaries() async throws {
        let engine = LiquidEngine()
        let cases = [
            ("true && false", "Y"), ("false && true", "N"),
            ("false && true or true", "Y"), ("true && false and false", "N"),
            ("true & 'and' or false", "Y"), ("1 == 1 && false", "Y")
        ]
        for (condition, expected) in cases {
            let source = "{% if \(condition) %}Y{% else %}N{% endif %}"
            #expect(try await engine.render(template: source, syntaxMode: .lax) == expected)
        }
        #expect(throws: LiquidError.self) {
            try LiquidTemplate("{% if true && false %}Y{% endif %}", syntaxMode: .strict2)
        }
    }
    // Provenance: Shopify/liquid-spec 84bf25e, basics/filter-edge-cases.yml:282,
    // truncate_zero_length. Additional cases protect the general rule and quotas.
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func truncateRetainsEndingAtNonpositiveLength(mode: LiquidSyntaxMode) async throws {
        let source = "{{ text | truncate: length, ending }}"
        let parsed = try LiquidTemplate(source, syntaxMode: mode)
        let engine = LiquidEngine()
        let cases: [(String, Int, String, String)] = [
            ("hello", 0, "...", "..."), ("", 0, "...", ""),
            ("", -1, "...", "..."), ("hello", Int.min, "...", "..."),
            ("é", 1, "...", "é"), ("e\u{301}", 1, "...", "..."),
            ("hello", 0, "✨", "✨"), ("hello", 0, "", "")
        ]
        for (text, length, ending, expected) in cases {
            let context: LiquidObject = ["text": .string(text), "length": .integer(Int64(length)), "ending": .string(ending)]
            #expect(try await engine.render(template: source, context: context, syntaxMode: mode).utf8.elementsEqual(expected.utf8))
            #expect(try await engine.render(parsed, context: context).utf8.elementsEqual(expected.utf8))
            let recovered = try await engine.renderWithDiagnostics(parsed, context: context)
            #expect(recovered.output.utf8.elementsEqual(expected.utf8) && recovered.diagnostics.isEmpty)
        }
        let error = await #expect(throws: LiquidError.self) {
            try await LiquidEngine(limits: .init(outputBytes: 2)).renderWithDiagnostics(parsed,
                context: ["text": "hello", "length": 0, "ending": "..."])
        }
        if case let liquidError? = error, liquidError.code == .limitExceeded, liquidError.message == "outputBytes" { } else { Issue.record("Truncation must retain output admission") }
    }
    // Provenance: liquid-spec 84bf25e, parser_errors/assign.yml:314 and
    // liquid_ruby/bare_bracket_access.yml; Ruby parser.rb#expression.
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func bareBracketRequiresReceiverOnlyInStrict2(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let source = "é\n{{ ['x'] }}"
        if mode == .strict2 {
            let error = #expect(throws: LiquidError.self) { try LiquidTemplate(source, syntaxMode: mode) }
            if case let liquidError? = error, liquidError.code == .syntax, case let (message, line, column) = (liquidError.message, liquidError.line, liquidError.column) {
                #expect(message.contains("Bare bracket access is not allowed"))
                #expect(line == 2 && column == 4)
            } else { Issue.record("Bare brackets must fail during parsing") }
            await #expect(throws: LiquidError.self) {
                try await engine.renderWithDiagnostics(template: source, context: ["x": "ok"], syntaxMode: mode)
            }
            #expect(throws: LiquidError.self) {
                try LiquidTemplate("{% assign value = 'a' | append: ['x'] %}", syntaxMode: mode)
            }
        } else {
            let parsed = try LiquidTemplate(source, syntaxMode: mode)
            #expect(try await engine.render(parsed, context: ["x": "ok"]) == "é\nok")
            #expect(try await engine.render(template: source, context: ["x": "ok"], syntaxMode: mode) == "é\nok")
        }
        let property = try LiquidTemplate("{{ obj['x'] }}|{{ '[x]' }}", syntaxMode: mode)
        #expect(try await engine.render(property, context: ["obj": ["x": "ok"]]) == "ok|[x]")
        // Receiver syntax remains accepted; root `self` resolution is a separate
        // known evaluator difference, not silently bundled into this repair.
        _ = try LiquidTemplate("{{ self['x'] }}", syntaxMode: mode)
    }

    // Provenance: liquid-spec 84bf25e, parser_errors/adversarial_boundaries.yml:52;
    // pinned Ruby tags/for.rb#strict_parse and #lax_parse.
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func forModifiersPrecedeNamedAttributes(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["xs": [1, 2, 3]]
        for suffix in ["reversed limit: 2", "reversed limit: 2, offset: 0"] {
            let source = "{% for x in xs \(suffix) %}{{ x }}{% endfor %}"
            let parsed = try LiquidTemplate(source, syntaxMode: mode)
            #expect(try await engine.render(parsed, context: context) == "21")
            #expect(try await engine.render(template: source, context: context, syntaxMode: mode) == "21")
        }
        for (suffix, laxOutput) in [("limit: 2 reversed", "12"), (", reversed", "123"),
                                    ("reversed reversed", "321"), ("limit: 2,", "12"), (",", "123")] {
            let source = "{% for x in xs \(suffix) %}{{ x }}{% endfor %}"
            if mode == .lax {
                let parsed = try LiquidTemplate(source, syntaxMode: mode)
                #expect(try await engine.render(parsed, context: context) == laxOutput)
                let recovered = try await engine.renderWithDiagnostics(template: source, context: context, syntaxMode: mode)
                #expect(recovered.output == laxOutput && recovered.diagnostics.isEmpty)
            } else {
                let error = #expect(throws: LiquidError.self) { try LiquidTemplate(source, syntaxMode: mode) }
                if case let liquidError? = error, liquidError.code == .syntax, case let (message, line) = (liquidError.message, liquidError.line) {
                    #expect(message.contains("Invalid attribute in for loop")); #expect(line == 1)
                } else { Issue.record("Invalid attribute order must fail while parsing") }
                await #expect(throws: LiquidError.self) {
                    try await engine.renderWithDiagnostics(template: source, context: context, syntaxMode: mode)
                }
            }
        }
    }

    // Provenance: liquid-spec 84bf25e, basics/cycle.yml:55 and :66;
    // pinned Ruby tags/cycle.rb#maybe_dup_lookup. No mutable AST state.
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func unnamedVariableCyclesUseParsedSiteIdentity(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["x": "1", "obj": ["x": "1"]]
        for (source, expected) in [
            ("{% cycle x, '2' %}{% cycle x, '2' %}", "11"),
            ("{% for i in (1..3) %}{% cycle x, '2' %}{% cycle x, '2' %}{% endfor %}", "112211"),
            ("{% cycle obj.x, '2' %}{% cycle obj.x, '2' %}", "11"),
            ("{% cycle 'a', 'b' %}{% cycle 'a', 'b' %}{% cycle 'a', 'b' %}", "aba"),
            ("{% cycle 'named': x, '2' %}{% cycle 'named': x, '2' %}", "12")
        ] {
            let parsed = try LiquidTemplate(source, syntaxMode: mode)
            for _ in 0..<2 {
                #expect(try await engine.render(parsed, context: context) == expected)
                #expect(try await engine.render(template: source, context: context, syntaxMode: mode) == expected)
                let recovered = try await engine.renderWithDiagnostics(parsed, context: context)
                #expect(recovered.output == expected && recovered.diagnostics.isEmpty)
            }
        }
        // Include reuses the same parsed partial site; render isolates/restores it.
        let root = try LiquidTemplate("{% include 'a' %}{% include 'a' %}{% include 'b' %}{% render 'a', x: x %}{% include 'a' %}", syntaxMode: mode)
        let partials = try ["a": LiquidTemplate("{% cycle x, '2' %}", syntaxMode: mode),
                            "b": LiquidTemplate("{% cycle x, '2' %}", syntaxMode: mode)]
        #expect(try await engine.render(root, context: context, templates: partials) == "12111")
    }

    @Test func concurrentRendersKeepCycleSitesImmutable() async throws {
        let engine = LiquidEngine()
        let parsed = try LiquidTemplate("{% for i in (1..3) %}{% cycle x, '2' %}{% cycle x, '2' %}{% endfor %}")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<32 {
                group.addTask { () async throws -> Void in
                    let x = String(index)
                    let context: LiquidObject = ["x": .string(x)]
                    let expected = x + x + "22" + x + x
                    #expect(try await engine.render(parsed, context: context) == expected)
                    #expect(try await engine.renderWithDiagnostics(parsed, context: context).output == expected)
                }
            }
            try await group.waitForAll()
        }
    }

}
