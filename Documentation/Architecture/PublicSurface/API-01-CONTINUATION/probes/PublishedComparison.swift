import Liquid
@main struct Probe {
 static func main() async throws {
  let engine = LiquidEngine()
  let root = try LiquidTemplate("Hello, {{ name | escape }}!")
  print("RAW",try await engine.render(template:"{{ n }}",context:["n":42]))
  print("REUSE",try await engine.render(root,context:["name":"A&B"]))
  let r=try LiquidTemplateRegistry([.init("p.liquid",.raw("P"))])
  print("REGISTRY",try await engine.render(template:"A{% render 'p' %}B",registry:r))
  let measured=try await engine.renderWithMetrics(root,context:["name":"Ada"])
  print("METRICS",measured.output,measured.diagnostics.count,measured.metrics.sourceBytes,measured.metrics.outputBytes)
  let failing=try LiquidEngine(filters:[LiquidFilter("deny") { _,_,_ in throw LiquidFilterFailure("witness") }])
  let recovered=try await failing.renderWithDiagnostics(template:"A{{ 'x' | deny }}B")
  print("RECOVERY",recovered.output.debugDescription,recovered.diagnostics.count,recovered.diagnostics.first?.message ?? "missing")
  do { _=try await failing.render(template:"A{{ 'x' | deny }}B");print("ERROR unexpected-success") }
  catch { print("ERROR",String(reflecting:type(of:error)),String(describing:error)) }
 }
}
