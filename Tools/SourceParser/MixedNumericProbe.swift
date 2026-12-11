// SPDX-License-Identifier: Apache-2.0
// Qualification-only same-module probe; source values are exact decimal Ints
// and IEEE 754 bit patterns. Never evaluates fixture-supplied executable code.
import Foundation
private struct Row: Decodable { let id: String, integer: String, floatBits: String; let expectedOrder: Int }
@main struct MixedNumericProbe {
 static func main() async throws {
  guard CommandLine.arguments.count == 2 else { exit(2) }
  let input=try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
  let rows=try JSONDecoder().decode([Row].self,from:input)
  var out:[[String:Any]]=[]
  let engine=LiquidEngine(), renderer=Renderer()
  for row in rows {
   guard let i=Int(row.integer), let bits=UInt64(row.floatBits,radix:16) else { exit(3) }
   let d=Double(bitPattern:bits)
   guard d.isFinite else { exit(4) }
   let direct=try renderer.compareValues(i,d), reversed=try renderer.compareValues(d,i)
   let equality=try renderer.isEqual(i,d)
   var observations:[[String:Any]]=[]
   for mode in [LiquidSyntaxMode.lax,.strict,.strict2] {
    for (left,right,order) in [(LiquidValue.integer(i),LiquidValue.number(d),row.expectedOrder),(LiquidValue.number(d),LiquidValue.integer(i),-row.expectedOrder)] {
     for op in ["==","!=","<","<=",">",">="] {
      let expected:Bool
      switch op {case "==": expected=order == 0;case "!=": expected=order != 0;case "<": expected=order < 0;case "<=": expected=order <= 0;case ">": expected=order > 0;default: expected=order >= 0}
      let source="{% if a \(op) b %}T{% else %}F{% endif %}"
      let context:LiquidObject=["a":left,"b":right]
      let original=try LiquidTemplate(source,syntaxMode:mode)
      var parser=try SPParser(source,mode:mode); let candidate=try parser.conditionHarness().template
      let a=try await engine.renderWithDiagnostics(original,context:context)
      let b=try await engine.renderWithDiagnostics(candidate,context:context)
      observations.append(["mode":mode.rawValue,"op":op,"reversed":order == -row.expectedOrder && row.expectedOrder != 0 ? true : (left == .number(d)),"expected":expected ? "T":"F","oracle":a.output,"candidate":b.output,"oracleDiagnostics":a.diagnostics.map(\.message),"candidateDiagnostics":b.diagnostics.map(\.message)])
     }
    }
   }
   out.append(["id":row.id,"integer":row.integer,"floatBits":row.floatBits,"expectedOrder":row.expectedOrder,"direct":direct,"reversed":reversed,"equality":equality,"observations":observations])
  }
  print(String(decoding:try JSONSerialization.data(withJSONObject:out,options:[.sortedKeys]),as:UTF8.self))
 }
}
