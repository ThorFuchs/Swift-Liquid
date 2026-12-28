// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Shopify zero-division diagnostics")
struct ZeroDivisionDiagnosticTests {
    @Test func divisionAndModuloRetainErrorAndRecoveryBoundaries() async throws {
        let engine = LiquidEngine()
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for filter in ["divided_by", "modulo"] {
                let source = "before {{ 1 | \(filter): 0 }} after"
                let parsed = try LiquidTemplate(source, syntaxMode: mode)
                for parseFirst in [false, true] {
                    do {
                        if parseFirst { _ = try await engine.render(parsed) }
                        else { _ = try await engine.render(template: source, syntaxMode: mode) }
                        Issue.record("Expected zero division")
                    } catch let liquidError as LiquidError where liquidError.code == .runtime { let message = liquidError.message; #expect(message == "divided by 0") }
                    let result = try await parseFirst ? engine.renderWithDiagnostics(parsed) : engine.renderWithDiagnostics(template: source, syntaxMode: mode)
                    #expect(result.output == "before Liquid error (line 1): divided by 0 after")
                    #expect(result.diagnostics.count == 1 && result.diagnostics.first?.message == "divided by 0")
                }
            }
        }
        let partial = "first\n{{ 1 | divided_by: 0 }}"
        let result = try await engine.renderWithDiagnostics(template: "{% render 'p' %}", templates: ["p": partial])
        #expect(result.output.contains("Liquid error (p line 2): divided by 0"))
        #expect(result.diagnostics.count == 1 && result.diagnostics.first?.line == 2)
        let suffixed = try await engine.renderWithDiagnostics(template: "{% render 'p' %}", templates: ["p.liquid": partial])
        #expect(suffixed.output == result.output && suffixed.diagnostics.first?.templateName == "p")
        let root = try LiquidTemplate("{% render 'p' %}")
        let resolver = LiquidTemplateNameResolver(select: { $0 == "p" ? "P.liquid" : nil }, missing: { _ in "missing" })
        let mapped = try await engine.renderWithDiagnostics(root, partialSources: ["P.liquid": partial], resolver: resolver)
        #expect(mapped.output == result.output && mapped.diagnostics.first?.templateName == "p")
        let registry = try LiquidTemplateRegistry([.init("p.liquid", .raw(partial))])
        let exact = try await engine.renderWithDiagnostics(template: "{% render 'p' %}", registry: registry)
        #expect(exact.output.contains("Liquid error (p.liquid line 2): divided by 0"))
        #expect(exact.diagnostics.first?.templateName == "p.liquid")
    }

    @Test func floatZeroMatchesRubyAndCancellationRemainsTerminal() async throws {
        let engine = LiquidEngine()
        #expect(try await engine.render(template: "{{ 1.0 | divided_by: 0.0 }}") == "Infinity")
        let task = Task { () async throws -> String in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.render(template: "{{ 1 | modulo: 0 }}")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
