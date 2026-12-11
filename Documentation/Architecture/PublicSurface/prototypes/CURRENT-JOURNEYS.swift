import Foundation
import Liquid

@main struct Journeys {
 static func main() async throws {
  let engine = LiquidEngine()
  let first = try await engine.render(template: "Hello, {{ name | escape }}!", context: ["name": "Swift"])
  precondition(first == "Hello, Swift!")
  let root = try LiquidTemplate("Hello, {{ name }}!")
  let output = try await engine.render(root, context: ["name": "Ada"])
  precondition(output == "Hello, Ada!")
  let obj: LiquidObject = ["n": 42, "x": nil, "nested": ["key": "value"]]
  precondition(obj["missing"] == nil && obj["x"] == .null)
  let partials = try LiquidTemplateRegistry([.init("p", .raw("Hello"))])
  let composed = try await engine.render(template: "{% render 'p' %}", registry: partials)
  precondition(composed == "Hello")
  let greet = LiquidFilter("greet") { value, _, _ in
   guard case .string(let name) = value else { throw LiquidFilterFailure("Expected a name") }
   return .string("Hello, " + name)
  }
  let custom = try LiquidEngine(filters: [greet])
  let filtered = try await custom.render(template: "{{ 'Swift' | greet }}")
  precondition(filtered == "Hello, Swift")
  let host = LiquidHostObject("article", properties: [LiquidHostProperty("title") { "Swift Liquid" }])
  let hosted = try await engine.render(template: "{{ article.title }}", hostObjects: [host])
  precondition(hosted == "Swift Liquid")
  let recovered = try await engine.renderWithDiagnostics(template: "OK")
  precondition(recovered.output == "OK" && recovered.diagnostics.isEmpty)
  _ = try engine.inspect(root)
  _ = try engine.inspectDependencies(root, registry: partials)
  let measured = try await engine.renderWithMetrics(root, context: ["name": "Ada"])
  precondition(measured.output == "Hello, Ada!")
  let results = try await withThrowingTaskGroup(of: String.self, returning: [String].self) { group in
   for name in ["Ada", "Swift"] { group.addTask { try await engine.render(root, context: ["name": .string(name)]) } }
   var out: [String] = []; for try await value in group { out.append(value) }; return out
  }
  precondition(results.count == 2)
  print("API-01 current journey probe passed: J01 J02 J03 J04 J05 J06 J07 J08 J09 J10 (scoped witnesses)")
 }
}
