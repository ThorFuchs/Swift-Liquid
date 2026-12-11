import Liquid
func api03Consumer() async throws {
    let engine = LiquidEngine()
    let ordinary = try await engine.render(template: "Hello {{ name }}", context: ["name": "Ada"])
    let parsed = try engine.compile("Hello {{ name }}")
    let existing = try LiquidTemplate("Hello {{ name }}")
    let again = try await engine.render(existing, context: ["name": "Ada"])
    let registry = try LiquidTemplateRegistry([.init("p", .raw("Hello"))])
    let options = LiquidReportOptions(composition: .exactRegistry(registry), policy: .recover, collectMetrics: true)
    let report = try await engine.renderReport(parsed, context: ["name": "Ada"], options: options)
    if report.hasErrors { for issue in report.diagnostics { _ = (issue.code.rawValue, issue.phase, issue.source) } }
    _ = (ordinary, again, report.metrics)
}
