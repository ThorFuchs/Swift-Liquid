import Liquid
func publishedConsumer() async throws {
 let context: LiquidObject = ["name": "Ada", "missing": nil]
 let filter = LiquidFilter("greet") { value, _, _ in value }
 let engine = try LiquidEngine(filters: [filter])
 let t = try LiquidTemplate("Hello, {{ name }}")
 _ = try await engine.render(template: "Hello {{ name }}", context: context)
 _ = try await engine.render(t, context: context)
 _ = try await engine.renderWithDiagnostics(t, context: context)
 _ = try await engine.renderLocatingFailures(t, context: context)
 _ = try await engine.renderWithMetrics(t, context: context)
 _ = try await engine.renderWithDiagnosticsAndMetrics(t, context: context)
 let r = try LiquidTemplateRegistry([.init("p", .raw("Hello"))])
 _ = try await engine.render(t, context: context, registry: r)
 _ = try await engine.renderWithDiagnostics(t, context: context, registry: r)
 _ = try await engine.renderWithMetrics(t, context: context, registry: r)
 _ = try await engine.renderWithDiagnosticsAndMetrics(t, context: context, registry: r)
 _ = try engine.inspect(t)
 _ = try engine.inspectDependencies(t, registry: r)
}
