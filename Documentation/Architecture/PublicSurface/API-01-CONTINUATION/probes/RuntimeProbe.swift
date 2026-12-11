import Liquid
import Synchronization

final class Recorder: Sendable {
 let events = Mutex<[String]>([])
 func add(_ value:String) { events.withLock { $0.append(value) } }
 func take() -> [String] { events.withLock { let old=$0; $0=[]; return old } }
}
enum ForeignError: Error { case probe }
@main struct Probe {
 static func main() async throws {
  let calls=Recorder()
  let filter=LiquidFilter("mark") { value, _, _ in calls.add("filter"); return value }
  let engine=try LiquidEngine(filters:[filter])
  let root=try LiquidTemplate("{{ 'a' | mark }}{% render 'p' %}")
  let resolver=LiquidTemplateNameResolver(select:{ name in calls.add("resolver:"+name); return name },missing:{ _ in "missing" })
  let lazy=try await engine.render(root,partialSources:["p":"OK","unused":"{% if %}"],resolver:resolver)
  let lazyEvents=calls.take()
  print("LAZY output=\(lazy.debugDescription) callbacks=\(lazyEvents)")
  precondition(lazy=="aOK" && lazyEvents == ["filter","resolver:p"])
  let registry=try LiquidTemplateRegistry([.init("p",.raw("OK")),.init("unused",.raw("{% if %}"))])
  do { let out=try await engine.render(root,registry:registry); print("EXACT unexpected-success=\(out.debugDescription)"); throw ForeignError.probe }
  catch { let events=calls.take(); print("EXACT error=\(String(reflecting:type(of:error))) callbacks=\(events)"); precondition(events.isEmpty && !(error is ForeignError)) }
  let host=LiquidHostObject("article",properties:[LiquidHostProperty("title") { calls.add("host");return "T" }])
  let text=try LiquidTemplate("{{ article.title }}{% render 'p' %}")
  let withHost=try await engine.renderWithDiagnostics(text,hostObjects:[host],partialSources:["p":"P","unused":"{% if %}"],resolver:resolver)
  let hostEvents=calls.take(); print("HOST-LAZY output=\(withHost.output.debugDescription) callbacks=\(hostEvents) diagnostics=\(withHost.diagnostics.count)")
  precondition(withHost.output=="TP" && hostEvents==["host","resolver:p"] && withHost.diagnostics.isEmpty)
  _=try engine.inspect(root); _=try engine.inspectDependencies(root,registry:try LiquidTemplateRegistry([.init("p",.raw("OK"))]))
  let inspection=calls.take(); print("INSPECTION callbacks=\(inspection)"); precondition(inspection.isEmpty)
  let recover=try LiquidEngine(filters:[LiquidFilter("deny") { _,_,_ in calls.add("deny");throw LiquidFilterFailure("probe") }])
  let report=try await recover.renderWithDiagnostics(template:"A{{ 'x' | deny }}B")
  print("RECOVERY output=\(report.output.debugDescription) diagnostics=\(report.diagnostics.count) callbacks=\(calls.take())")
  precondition(report.diagnostics.count==1)
  let foreign=try LiquidEngine(filters:[LiquidFilter("bad") { _,_,_ in calls.add("foreign");throw ForeignError.probe }])
  do { _=try await foreign.renderWithDiagnostics(template:"{{ 'x' | bad }}"); preconditionFailure("foreign error recovered") }
  catch ForeignError.probe { print("FOREIGN propagated callbacks=\(calls.take())") }
  let exact=try LiquidTemplateRegistry([.init("é.liquid",.raw("C")),.init("e\u{301}.liquid",.raw("D"))])
  let s=try await engine.render(template:"{% render 'é' %}{% render 'e\u{301}' %}",registry:exact)
  print("EXACT-IDENTITY output=\(s.debugDescription)");precondition(s=="CD")
  print("CAPABILITY PROBE PASSED")
 }
}
