import Liquid
func probe(engine: LiquidEngine, raw: String, parsed: LiquidTemplate, context: LiquidObject, registry: LiquidTemplateRegistry, hosts: [LiquidHostObject], resolver: LiquidTemplateNameResolver, environment: LiquidSystemEnvironment) async throws {
  _ = try await engine.renderWithDiagnosticsAndMetrics(template: raw, context: context, hostObjects: hosts, partialSources: [:], resolver: resolver)
}
