import Liquid
func probe(engine: LiquidEngine, raw: String, parsed: LiquidTemplate, context: LiquidObject, registry: LiquidTemplateRegistry, hosts: [LiquidHostObject], resolver: LiquidTemplateNameResolver, environment: LiquidSystemEnvironment) async throws {
  _ = try await engine.renderWithDiagnostics(template: raw, environment: environment, hostObjects: hosts, registry: registry)
}
