import Liquid
func probe(engine: LiquidEngine, raw: String, parsed: LiquidTemplate, context: LiquidObject, registry: LiquidTemplateRegistry, hosts: [LiquidHostObject], resolver: LiquidTemplateNameResolver, environment: LiquidSystemEnvironment) async throws {
  _ = try await engine.renderWithMetrics(parsed, context: context, hostObjects: hosts, partialSources: [:], resolver: resolver)
}
