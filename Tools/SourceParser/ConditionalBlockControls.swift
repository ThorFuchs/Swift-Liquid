// SPDX-License-Identifier: Apache-2.0
// Synchronized, invocation-owned qualification controls for experimental blocks.
import Foundation
private struct BlockControlFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw BlockControlFailure(message: message) } }
private final class BlockTrace: @unchecked Sendable {
 private let lock=NSLock();private var values:[String]=[]
 func hit(_ value:String){lock.lock();values.append(value);lock.unlock()}
 func snapshot()->[String]{lock.lock();defer{lock.unlock()};return values}
}
private final class BlockGate: @unchecked Sendable { let reached=DispatchSemaphore(value:0);let resume=DispatchSemaphore(value:0) }
private final class BlockFlag: @unchecked Sendable {
 private let lock=NSLock();private var value=false
 func mark(){lock.lock();value=true;lock.unlock()}
 func observed()->Bool{lock.lock();defer{lock.unlock()};return value}
}
@main struct ConditionalBlockControls {
 static func main() async throws {
  var rows:[[String:Any]]=[]
  for mode:LiquidSyntaxMode in [.lax,.strict,.strict2] {
   do {
    let trace=BlockTrace()
    let hosts=[LiquidHostObject("left",properties:[LiquidHostProperty("v"){trace.hit("left");return "A"}]),
      LiquidHostObject("chosen",properties:[LiquidHostProperty("v"){trace.hit("chosen");return "C"}]),
      LiquidHostObject("skipped",properties:[LiquidHostProperty("v"){trace.hit("skipped");return "S"}]),
      LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){trace.hit("hidden");return "H"}])]
    let filter=LiquidFilter("mark"){value,_,_ in trace.hit("filter");return value}
    let engine=try LiquidEngine(filters:[filter],strictFilters:true)
    let source="{% if left.v=='A' %}{{ chosen.v | mark }}{% elsif skipped.v=='S' %}{{ hidden.v | mark }}{% else %}{{ hidden.v }}{% endif %}"
    var parser=try SPParser(source,mode:mode);let parsed=try parser.parse();let before=trace.snapshot()
    let inspection=try engine.inspect(parsed.template);let dependencies=try engine.inspectDependencies(parsed.template,templates:[:])
    let result=try await engine.renderWithDiagnostics(parsed.template,hostObjects:hosts)
    try require(before.isEmpty && result.output=="C" && result.diagnostics.isEmpty && trace.snapshot()==["left","chosen","filter"],"conditional capability trace")
    try require(inspection.variableRoots.contains("left") && inspection.variableRoots.contains("skipped") && dependencies.edges.isEmpty,"conditional inspection")
    rows.append(["kind":"capability", "mode":mode.rawValue,"sourceBytes":Array(source.utf8),"output":result.output,"trace":trace.snapshot(),"inspectionRoots":inspection.variableRoots,"dependencies":dependencies.edges.count])
   }
   do {
    let trace=BlockTrace()
    let hidden=LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){trace.hit("hidden");return "H"}])
    let source="{% if false %}A{% else %}B{% else %}{{ hidden.v }}{% elsif hidden.v %}{{ hidden.v }}{% endif %}"
    var parser=try SPParser(source,mode:mode);let parsed=try parser.parse()
    let inspection=try LiquidEngine().inspect(parsed.template)
    let result=try await LiquidEngine().renderWithDiagnostics(parsed.template,hostObjects:[hidden])
    try require(result.output=="B" && trace.snapshot().isEmpty && !inspection.variableRoots.contains("hidden"),"discarded branch gained authority")
    rows.append(["kind":"discarded", "mode":mode.rawValue,"output":result.output,"trace":trace.snapshot(),"inspectionRoots":inspection.variableRoots])
   }
   do {
    let trace=BlockTrace()
    let host=LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){trace.hit("hidden");return "H"}])
    let source="{% if false %}A{% else %}B{% elsif +hidden.v %}{{ hidden.v }}{% endif %}"
    var parser=try SPParser(source,mode:mode)
    do {let result=try parser.parse();_ = try await LiquidEngine().renderWithDiagnostics(result.template,hostObjects:[host]);throw BlockControlFailure(message:"invalid discarded header published AST")}
    catch SPFailure.unsupported { }
    catch LiquidError.syntax { }
    try require(trace.snapshot().isEmpty,"invalid discarded header invoked host")
    rows.append(["kind":"discarded-invalid-header","mode":mode.rawValue,"publishedAST":false,"trace":trace.snapshot()])
   }
   do {
    let source="before\n{% if 5 > 'x' %}{% assign y = 1 %}{% endif %}after"
    var parser=try SPParser(source,mode:mode);let parsed=try parser.parse();let engine=LiquidEngine()
    let result=try await engine.renderWithDiagnostics(parsed.template)
    let message="comparison of Integer with String failed"
    let expected=mode == .strict2 ? "before\nLiquid error (line 2): \(message)after" : "before\nafter"
    try require(result.output==expected && result.diagnostics.count==1 && result.diagnostics[0].message==message && result.diagnostics[0].line==2,"conditional error recovery or source location")
    do {_=try await engine.render(parsed.template);throw BlockControlFailure(message:"raising mode suppressed error")}
    catch LiquidError.rendering(let reason) {try require(reason==message,"wrong raised error")}
    rows.append(["kind":"diagnostic","mode":mode.rawValue,"output":result.output,"message":message,"line":2,"raised":true])
   }
   for depth in [13,14,15,16] {
    let source=String(repeating:"{% if true %}",count:depth)+"x"+String(repeating:"{% endif %}",count:depth)
    var parser=try SPParser(source,mode:mode,limits:LiquidLimits(nestingDepth:16))
    do { let result=try parser.parse();try require(depth<=14,"nesting exceeded limit");let output=try await LiquidEngine().render(result.template);try require(output=="x","nested render");rows.append(["kind":"depth","mode":mode.rawValue,"depth":depth,"outcome":"output","work":result.work]) }
    catch LiquidError.limitExceeded("nestingDepth") {try require(depth>=15,"valid nesting rejected");rows.append(["kind":"depth","mode":mode.rawValue,"depth":depth,"outcome":"nestingDepth","publishedAST":false])}
   }
   for count in [16,64,256] {
    let source="{% if false %}x"+String(repeating:"{% elsif false %}y",count:count)+"{% else %}z{% endif %}"
    var parser=try SPParser(source,mode:mode);let result=try parser.parse();let output=try await LiquidEngine().render(result.template)
    try require(output=="z" && result.work.reduce(0,+) <= source.utf8.count*32+4096,"wide branch work")
    rows.append(["kind":"wide", "mode":mode.rawValue,"branches":count,"bytes":source.utf8.count,"work":result.work,"output":output])
   }
   for count in [16,64,256] {
    let source=String(repeating:"{% if true %}x{% endif %}",count:count)
    var parser=try SPParser(source,mode:mode);let result=try parser.parse();let output=try await LiquidEngine().render(result.template)
    try require(output==String(repeating:"x",count:count) && result.work.reduce(0,+) <= source.utf8.count*32+4096,"independent-block work")
    rows.append(["kind":"independent", "mode":mode.rawValue,"blocks":count,"bytes":source.utf8.count,"work":result.work])
   }
   for count in [1024,32768,131072] {
    let source="{% if true %}"+String(repeating:"x",count:count)+"{% endif %}"
    var parser=try SPParser(source,mode:mode);let result=try parser.parse();let output=try await LiquidEngine().render(result.template)
    try require(output.utf8.count==count && result.work.reduce(0,+) <= source.utf8.count*32+4096,"long-body work")
    rows.append(["kind":"long-body", "mode":mode.rawValue,"bytes":source.utf8.count,"work":result.work,"outputBytes":output.utf8.count])
   }
   do {
    let count=126,source=String(repeating:"{% if true %}",count:count)+"x"+String(repeating:"{% endif %}",count:count)
    do { var parser=try SPParser(source,mode:mode,limits:LiquidLimits(nestingDepth:128));let result=try parser.parse();try require(result.work[0]==source.utf8.count,"deep source admission") }
    try Task.checkCancellation()
    rows.append(["kind":"deep-destruction","mode":mode.rawValue,"depth":count,"outcome":"completed"])
   }
   for stage in ["open","header","branch","close","final-validation"] {
    let source="{% if false %}A{% elsif true %}B{% else %}C{% endif %}",gate=BlockGate()
    let task=Task.detached {
     var parser=try SPParser(source,mode:mode,blockCheckpoint:{current,_ in if current==stage {gate.reached.signal();gate.resume.wait()} })
     return try parser.parse().work
    }
    let reached=await withCheckedContinuation{(c:CheckedContinuation<Bool,Never>) in DispatchQueue.global().async{c.resume(returning:gate.reached.wait(timeout:.now()+5) == .success)}}
    task.cancel();gate.resume.signal();try require(reached,"missing block checkpoint \(stage)")
    do {_=try await task.value;throw BlockControlFailure(message:"cancelled block published AST")}
    catch is CancellationError {rows.append(["kind":"cancellation","mode":mode.rawValue,"stage":stage,"outcome":"CancellationError","publishedAST":false])}
   }
   let long="{% if false %}"+String(repeating:"{% elsif false %}y",count:64)+"{% else %}z{% endif %}"
   var complete=try SPParser(long,mode:mode);let work=try complete.parse().work;let ceiling=work.reduce(0,+)-2;let flag=BlockFlag()
   var exhausted=try SPParser(long,mode:mode,workCeiling:ceiling,blockCheckpoint:{stage,_ in if stage=="branch" {flag.mark()}})
   do {_=try exhausted.parse();throw BlockControlFailure(message:"work exhaustion published AST")}
   catch LiquidError.limitExceeded("parseWork") {try require(flag.observed(),"work control missed branch");rows.append(["kind":"exhaustion","mode":mode.rawValue,"outcome":"parseWork","publishedAST":false,"ceiling":ceiling,"work":exhausted.observedWork])}
  }
  print(String(decoding:try JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]),as:UTF8.self))
 }
}
