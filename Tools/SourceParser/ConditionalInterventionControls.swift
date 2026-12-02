// SPDX-License-Identifier: Apache-2.0
// Focused SP-D26, SP-D27 and SP-D28 qualification; not linked by Liquid.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
private struct ControlFailure: Error, CustomStringConvertible { let description: String }
private func require(_ value: Bool, _ why: String) throws { if !value { throw ControlFailure(description: why) } }
private final class Trace: @unchecked Sendable {
 private let lock = NSLock(); private var calls: [String] = []
 func hit(_ name: String) { lock.lock(); defer { lock.unlock() }; calls.append(name) }
 func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return calls }
}
@main struct ConditionalInterventionControls {
 static func main() async {
  var rows: [[String: Any]] = []
  func run(_ id: String, _ body: () async throws -> [String: Any]) async {
   do { var row = try await body(); row["id"] = id; row["status"] = "pass"; rows.append(row) }
   catch { rows.append(["id": id, "status": "fail", "error": String(describing: error)]) }
  }
  await run("sp031/trailing-header/lax") {
   let source = "{% if true xyz %}A{% endif %}"; var parser = try SPParser(source, mode: .lax)
   let result = try parser.parse(); let engine = LiquidEngine(); let rendered = try await engine.renderWithDiagnostics(result.template)
   guard case .template(let nodes) = result.template.ast, nodes.count == 1,
         case .if(let condition, _, _, _, _) = nodes[0],
         case .unknownCondition(let left, let name, let right) = condition,
         case .literal(.boolean(true)) = left, name.string == "xyz",
         case .literal(.null) = right else { throw ControlFailure(description:"wrong unknown-condition AST") }
   try require(rendered.output == "Liquid error (line 1): Unknown operator xyz", "unknown operator output")
   try require(rendered.diagnostics.count == 1 && rendered.diagnostics[0].message == "Unknown operator xyz", "unknown operator diagnostic")
   do { _ = try await engine.render(result.template); throw ControlFailure(description:"unknown operator did not raise") }
   catch LiquidError.rendering(let message) { try require(message == "Unknown operator xyz", "wrong error identity") }
   return ["sourceBytes": Array(source.utf8), "output": rendered.output, "diagnostic": rendered.diagnostics[0].message]
  }
  await run("unknown-operator/operand-order") {
   let trace=Trace();let hosts=[LiquidHostObject("left", properties:[LiquidHostProperty("v"){trace.hit("left");return 1}]), LiquidHostObject("right", properties:[LiquidHostProperty("v"){trace.hit("right");return 2}])]
   let source="{% if left.v xyz right.v %}A{% endif %}";var parser=try SPParser(source,mode:.lax);let parsed=try parser.parse()
   let result=try await LiquidEngine().renderWithDiagnostics(parsed.template,hostObjects:hosts)
   try require(trace.snapshot()==["left","right"] && result.diagnostics.count==1 && result.diagnostics[0].message=="Unknown operator xyz", "wrong operand order or diagnostic")
   return ["sourceBytes":Array(source.utf8),"trace":trace.snapshot(),"output":result.output]
  }
  await run("unknown-operator/short-circuit") {
   let trace=Trace();let hosts=[LiquidHostObject("left",properties:[LiquidHostProperty("v"){trace.hit("left");return 1}]),LiquidHostObject("right",properties:[LiquidHostProperty("v"){trace.hit("right");return 2}])]
   let source="{% if false and left.v xyz right.v %}A{% else %}B{% endif %}";var parser=try SPParser(source,mode:.lax);let parsed=try parser.parse()
   let result=try await LiquidEngine().renderWithDiagnostics(parsed.template,hostObjects:hosts)
   try require(trace.snapshot().isEmpty && result.output=="B" && result.diagnostics.isEmpty,"short-circuit evaluated unknown operator")
   return ["sourceBytes":Array(source.utf8),"trace":trace.snapshot(),"output":result.output]
  }
  await run("unknown-operator/no-suffix-search") {
   let trace=Trace();let host=LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){trace.hit("hidden");return 1}])
   let sources=["{% if +hidden.v xyz 1 %}A{% endif %}","{% if true xyz +hidden.v %}A{% endif %}","{% if true xyz hidden.v extra %}A{% endif %}"]
   for source in sources {
    var parser=try SPParser(source,mode:.lax)
    do { let parsed=try parser.parse();_ = try await LiquidEngine().render(parsed.template,hostObjects:[host]);throw ControlFailure(description:"invalid suffix published AST") }
    catch SPFailure.unsupported { }
    catch LiquidError.syntax { }
   }
   try require(trace.snapshot().isEmpty,"invalid suffix invoked host")
   return ["sources":sources.map{Array($0.utf8)},"trace":trace.snapshot(),"publishedAST":false]
  }
  for (id,source) in [("sp031/elsif/lax","{% if false %}A{% elsif 2>1 %}B{% else %}C{% endif %}"),("sp031/unless-elsif/lax","{% unless true %}A{% elsif 2>1 %}B{% else %}C{% endunless %}")] {
   await run(id) { var parser=try SPParser(source,mode:.lax);let parsed=try parser.parse();let output=try await LiquidEngine().render(parsed.template);try require(output=="B","wrong comparison output");return ["sourceBytes":Array(source.utf8),"output":output] }
  }
  for mode: LiquidSyntaxMode in [.lax,.strict,.strict2] {
   await run("closing-suffix/original-work/\(mode.rawValue)") {
    let source="{% if true %}T{% else %}F{% endif %}";var parser=try SPParser(source,mode:mode);let parsed=try parser.parse()
    try require(parsed.work == [36,46,0,28,26,1],"ordinary closing-directive accounting changed")
    return ["sourceBytes":Array(source.utf8),"work":parsed.work]
   }
   await run("sp031/end-markup/\(mode.rawValue)") {
    let source="{% if true %}A{% endif ignored %}";var parser=try SPParser(source,mode:mode);let parsed=try parser.parse();let output=try await LiquidEngine().render(parsed.template)
    try require(output=="A","closing suffix output");return ["sourceBytes":Array(source.utf8),"output":output]
   }
   await run("closing-suffix/inert/\(mode.rawValue)") {
    let trace=Trace();let hosts=[LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){trace.hit("hidden");return "H"}]),LiquidHostObject("live",properties:[LiquidHostProperty("v"){trace.hit("live");return "L"}])]
    let filter=LiquidFilter("mark"){value,_,_ in trace.hit("filter");return value};let engine=try LiquidEngine(filters:[filter],strictFilters:true)
    let source="{% if true %}A{% endif hidden.v | mark %}{{ live.v | mark }}";var parser=try SPParser(source,mode:mode);let parsed=try parser.parse()
    let inspection=try engine.inspect(parsed.template);let dependencies=try engine.inspectDependencies(parsed.template,templates:[:]);let output=try await engine.render(parsed.template,hostObjects:hosts)
    try require(output=="AL" && trace.snapshot()==["live","filter"] && !inspection.variableRoots.contains("hidden") && inspection.variableRoots.contains("live") && dependencies.edges.isEmpty,"closing suffix gained capability or separate frame was lost")
    return ["sourceBytes":Array(source.utf8),"output":output,"trace":trace.snapshot(),"inspectionRoots":inspection.variableRoots,"dependencies":dependencies.edges.count]
   }
   await run("closing-suffix/mismatch/\(mode.rawValue)") {
    let source="{% if true %}A{% endunless hidden.v %}";var parser=try SPParser(source,mode:mode)
    do {_=try parser.parse();throw ControlFailure(description:"mismatched close published AST")}
    catch LiquidError.syntax { return ["sourceBytes":Array(source.utf8),"publishedAST":false] }
   }
   if mode != .lax {
    await run("unknown-operator/rejected/\(mode.rawValue)") {
     let source="{% if true xyz %}A{% endif %}";var parser=try SPParser(source,mode:mode)
     do {_=try parser.parse();throw ControlFailure(description:"strict unknown operator published AST")}
     catch LiquidError.syntax {return ["sourceBytes":Array(source.utf8),"publishedAST":false]}
     catch SPFailure.unsupported {return ["sourceBytes":Array(source.utf8),"publishedAST":false]}
    }
   }
  }
  let failures=rows.filter{($0["status"] as? String) != "pass"}.count
  let object:[String:Any]=["rows":rows,"failures":failures]
  do { print(String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)) }
  catch { print("cannot encode controls");exit(2) }
  if failures != 0 { exit(1) }
 }
}
