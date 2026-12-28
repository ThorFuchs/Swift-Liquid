// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Partial argument syntax")
struct PartialArgumentCompatibilityTests {
    @Test func includeForRendersScalarOnceAndScopesArguments() async throws {
        let engine = LiquidEngine()
        let invalid = "{% if %}"
        #expect(try await engine.render(template: "ok", templates: ["unused": invalid]) == "ok")
        await #expect(throws: LiquidError.self) { try await engine.render(template: "{% include 'unused' %}", templates: ["unused": invalid]) }
        let exact = try LiquidTemplateRegistry([.init("unused", .raw(invalid))])
        await #expect(throws: LiquidError.self) { try await engine.render(template: "ok", registry: exact) }
        let bounded = LiquidEngine(limits: .init(sourceBytes: 4))
        await #expect(throws: LiquidError.self) { try await bounded.render(template: "ok", templates: ["unused": invalid]) }
        let resolver = LiquidTemplateNameResolver(select: { name in
            name.lowercased() == "card" ? "card.liquid" : nil
        }, missing: { "Could not find asset " + $0 })
        let mapped = try LiquidTemplate("{% include chosen %}")
        #expect(try await engine.render(mapped, context: ["chosen": "CARD"], partialSources: ["card.liquid": "found"], resolver: resolver) == "found")
        #expect(try await engine.renderLocatingFailures(mapped, context: ["chosen": "CARD"], partialSources: ["card.liquid": "found"], resolver: resolver) == "found")
        let missing = try await engine.renderWithDiagnostics(mapped, context: ["chosen": "absent"], partialSources: ["card.liquid": "found"], resolver: resolver)
        #expect(missing.diagnostics.first?.message == "Could not find asset absent")
        let sequential = "{% include 'p', a: one, b: a %}|{{ a }}"
        let sequentialContext: LiquidObject = ["one": 1, "a": "outer"]
        #expect(try await engine.render(template: sequential, context: sequentialContext, templates: ["p": "{{ a }}-{{ b }}"]) == "1-1|outer")
        let priorProfile = try LiquidTemplateRegistry([.init("p", .raw("{{ a }}-{{ b }}"))])
        #expect(try await engine.render(template: sequential, context: sequentialContext, registry: priorProfile) == "1-outer|outer")
        #expect(try await engine.render(template: "{% include 'p', _for: 'a', _with: 'b' %}", templates: ["p": "{{ _for }}:{{ _with }}"], syntaxMode: .strict2) == "a:b")
        let context: LiquidObject = ["product": ["title": "Widget"], "entry": "outer", "prefix": "host"]
        let source = "{% include 'p' for product as entry, prefix: '>' %}|{{ entry }}|{{ prefix }}"
        let partial = "{{ prefix }}[{{ entry.title }}]"
        let registry = try LiquidTemplateRegistry([.init("p", .raw(partial))])
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            #expect(try await engine.render(template: source, context: context, registry: registry, syntaxMode: mode) == ">[Widget]|outer|host")
            #expect(try await engine.render(template: source, context: context, templates: ["p": partial], syntaxMode: mode) == ">[Widget]|outer|host")
            let dynamic = "{% assign page = 'product' %}{% include page for product %}"
            #expect(try await engine.render(template: dynamic, context: context, templates: ["product": "{{ product.title }}"], syntaxMode: mode) == "Widget")
            #expect(try await engine.render(template: "{% include 'p' for missing as entry %}", registry: registry, syntaxMode: mode) == "[]")
            let arrayContext: LiquidObject = ["items": [["title": "A"], ["title": "B"]]]
            #expect(try await engine.render(template: "{% include 'p' for items as entry, prefix: '>' %}", context: arrayContext, registry: registry, syntaxMode: mode) == ">[A]>[B]")
        }
    }
    @Test func dynamicIncludeWithUsesResolvedNameAsDefaultAlias() async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["tpl": "product", "featured": "Widget"]
        let source = "{% include tpl with featured, tpl: 'named' %}"
        let partial = "{{ product }}|{{ tpl }}"
        let registry = try LiquidTemplateRegistry([.init("product", .raw(partial))])
        let literalFirst = try LiquidTemplateRegistry([.init("tpl", .raw("literal={{ tpl }}")), .init("product", .raw(partial))])
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            #expect(try await engine.render(template: source, context: context, registry: registry, syntaxMode: mode) == "Widget|named")
            #expect(try await engine.render(template: source, context: context, templates: ["product": partial], syntaxMode: mode) == "Widget|named")
            #expect(try await engine.render(template: source, context: context, registry: literalFirst, syntaxMode: mode) == "literal=Widget")
            #expect(try await engine.render(template: "{% include tpl %}", context: context, templates: ["tpl": "literal", "product": "dynamic"], syntaxMode: mode) == "dynamic")
            for invalid in ["{% include missing %}", "{% include 1 %}", "{% include nil %}"] {
                do { _ = try await engine.render(template: invalid, syntaxMode: mode); Issue.record("Expected illegal include name") }
                catch let liquidError as LiquidError where liquidError.code == .runtime { let message = liquidError.message; #expect(message.contains("Illegal template name")) }
                let recovered = try await engine.renderWithDiagnostics(template: invalid, syntaxMode: mode)
                #expect(recovered.diagnostics.first?.message.contains("Illegal template name") == true)
            }
            let result = try await engine.renderWithDiagnostics(template: source, context: context, registry: registry, syntaxMode: mode)
            #expect(result.output == "Widget|named" && result.diagnostics.isEmpty)
        }
    }
    @Test func laxPartialAttributesIgnoreUnrecognizedPunctuation() async throws {
        let engine = LiquidEngine()
        let partial = "{{ a }}:{{ b }}"
        let registry = try LiquidTemplateRegistry([.init("p", .raw(partial))])
        for tag in ["include", "render"] {
            let source = "{% \(tag) 'p' !!! a: 'A' ~~~ b: 'B' %}"
            #expect(try await engine.render(template: source, registry: registry, syntaxMode: .lax) == "A:B")
            #expect(try await engine.render(template: "{% \(tag) 'p' a: '!' b: '~' %}", registry: registry, syntaxMode: .lax) == "!:~")
            for mode in [LiquidSyntaxMode.strict, .strict2] {
                #expect(throws: LiquidError.self) { try LiquidTemplate(source, syntaxMode: mode) }
            }
            #expect(throws: LiquidError.self) { try LiquidTemplate("{% \(tag) !!! 'p' %}", syntaxMode: .lax) }
        }
    }
    @Test func renderForNonEnumerableValuesRendersOnce() async throws {
        let engine = LiquidEngine()
        let partial = "{{ item }}:{{ forloop.index }}"
        let registry = try LiquidTemplateRegistry([.init("p", .raw(partial))])
        let templates = ["p": try LiquidTemplate(partial)]
        let cases: [(String, LiquidObject, String)] = [
            ("{% render 'p' for 'abc' as item %}", [:], "abc:"),
            ("{% render 'p' for missing as item, item: value %}", ["value": "outer"], "outer:"),
            ("{% render 'p' for value as item %}", ["value": 12], "12:"),
            ("{% render 'p' for values as item %}", ["values": []], ""),
            ("{% render 'p' for (1..2) as item %}", [:], "1:12:2"),
            ("{% render 'p' for values as item %}", ["values": ["a", "b"]], "a:1b:2")
        ]
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for (source, context, expected) in cases {
                let parsed = try LiquidTemplate(source, syntaxMode: mode)
                #expect(try await engine.render(parsed, context: context, templates: templates) == expected)
                let recovered = try await engine.renderWithDiagnostics(parsed, context: context, registry: registry)
                #expect(recovered.output == expected && recovered.diagnostics.isEmpty)
            }
        }
        let objectPartial = "{{ item[0] }}={{ item[1] }};"
        let objectRegistry = try LiquidTemplateRegistry([.init("p", .raw(objectPartial))])
        let object = LiquidObject([.init("a", 1), .init("b", 2)])
        #expect(try await engine.render(template: "{% render 'p' for values as item %}", context: ["values": .object(object)], registry: objectRegistry) == "a=1;b=2;")
        let scalarSource = "{% render 'p' for 'abc' as item %}"
        await #expect(throws: LiquidError.self) {
            try await LiquidEngine(limits: .init(outputBytes: 1)).render(template: scalarSource, registry: registry)
        }
        let task = Task { () async throws -> String in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.render(template: scalarSource, registry: registry)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
    @Test func aliasesAndCommaSeparatedBindings() async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["items": ["a", "b"], "value": "v"]
        let templates = ["p": try LiquidTemplate("{{ prefix }}[{{ item }}]")]
        let registry = try LiquidTemplateRegistry([.init("p", .raw("{{ prefix }}[{{ item }}]"))])
        let cases = [
            ("{% render 'p' for items as item, prefix: '>' %}", ">[a]>[b]"),
            ("{% render 'p' with value as item, prefix: '>' %}", ">[v]"),
            ("{% include 'p' for items as item %}", "[a][b]"),
            ("{% include 'p' with value as item, prefix: '>' %}", ">[v]")
        ]
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for (source, expected) in cases {
                let parsed = try LiquidTemplate(source, syntaxMode: mode)
                #expect(try await engine.render(parsed, context: context, templates: templates) == expected, "\(source)")
                let result = try await engine.renderWithDiagnostics(parsed, context: context, registry: registry)
                #expect(result.output == expected && result.diagnostics.isEmpty, "\(source)")
            }
        }
        let source = "{% render 'p' for items as item, prefix: '>' %}"
        await #expect(throws: LiquidError.self) { try await LiquidEngine(limits: .init(outputBytes: 1)).render(template: source, context: context, registry: registry) }
        let task = Task { () async throws -> String in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.render(template: source, context: context, registry: registry)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
