// SPDX-License-Identifier: Apache-2.0
// Qualification-only synchronous gates and explicit host capabilities.
import Foundation
private struct Failure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
private final class Calls: @unchecked Sendable {
 private let lock=NSLock(); private var entries:[String]=[]
 func hit(_ x:String) { lock.lock(); entries.append(x); lock.unlock() }
 func trace()->[String] {lock.lock();defer{lock.unlock()};return entries}
}
private final class Gate: @unchecked Sendable { let reached=DispatchSemaphore(value:0);let resume=DispatchSemaphore(value:0) }
private final class Flag: @unchecked Sendable {
 private let lock=NSLock();private var value=false
 func mark(){lock.lock();value=true;lock.unlock()}
 func marked()->Bool{lock.lock();defer{lock.unlock()};return value}
}
@main struct RecoveryControls {
 static func main() async throws {
  var rows:[[String:Any]]=[]
  let calls=Calls()
  let hosts=[LiquidHostObject("h",properties:[LiquidHostProperty("v"){calls.hit("h");return "H"}]),LiquidHostObject("hidden",properties:[LiquidHostProperty("v"){calls.hit("hidden");return "X"}]),LiquidHostObject("visible",properties:[LiquidHostProperty("v"){calls.hit("visible");return "V"}])]
  let source="{% comment %}{{ hidden.v ! true }}{% endcomment %}{% raw %}{{ hidden.v ! true }}{% endraw %}{{ h.v ! true }}{{ visible.v }}"
  var parser=try SPParser(source,mode:.lax);let result=try parser.parse()
  try require(calls.trace().isEmpty,"capability invoked while parsing")
  try require(result.recoveries.count==1,"missing recovery diagnostic")
  let recovery=result.recoveries[0]
  try require(recovery.diagnostic=="Ignored standalone exclamation suffix","wrong diagnostic")
  try require(result.frames.contains(where:{$0.executable && $0.body.contains(recovery.span)}),"recovery escaped owned expression")
  let suffix=String(decoding:result.source.bytes[recovery.span.range],as:UTF8.self)
  try require(suffix=="! true ","wrong recovery source bytes")
  let engine=LiquidEngine();let inspection=try engine.inspect(result.template)
  try require(!inspection.variableRoots.contains("hidden") && inspection.variableRoots.contains("h") && inspection.variableRoots.contains("visible"),"protected inspection roots")
  let graph=try engine.inspectDependencies(result.template,templates:[:]);try require(graph.edges.isEmpty,"unexpected dependency")
  let rendered=try await engine.renderWithDiagnostics(result.template,hostObjects:hosts)
  try require(rendered.output=="{{ hidden.v ! true }}HV" && rendered.diagnostics.isEmpty && calls.trace()==["h","visible"],"source ownership or trace failure")
  rows.append(["kind":"ownership","output":rendered.output,"trace":calls.trace(),"recovery":recovery.diagnostic,"span":[recovery.span.start.offset,recovery.span.end.offset],"sourceBytes":Array(suffix.utf8),"line":result.source.line(at:recovery.span.start.offset),"column":result.source.column(at:recovery.span.start.offset),"inspectionRoots":inspection.variableRoots,"dependencies":graph.edges.count])
  for source in ["{{ h.v ! hidden.v }}", "{{ h.v ! true | visible_probe }}", "{{ h.v ! true }}{% render 'p' %}", "{{ h.v!true }}", "{{ h.v !true }}", "{{ h.v(hidden.v) }}", "{{ h.v() | visible_probe }}", "{{ 1e3[hidden.v] }}", "{{ +h.v }}", "{{ .h.v }}"] {
   let counter=Calls();let h=LiquidHostObject("h",properties:[LiquidHostProperty("v"){counter.hit("h");return "H"}])
   _=h
   var p=try SPParser(source,mode:.lax)
   do {_=try p.parse();throw Failure(message:"unapproved suffix published AST")}
   catch SPFailure.unsupported {try require(counter.trace().isEmpty,"rejected suffix invoked host");rows.append(["kind":"rejection","source":source,"outcome":"unsupported","calls":counter.trace(),"publishedAST":false,"work":p.observedWork])}
  }
  for (source,diagnostic,expected,expectedCalls) in [("{{ h.v() }}","Ignored empty call suffix","H",["h"]),("{{ 1e3 }}","Interpreted digit-leading lax root","EX",[String]())] {
   let local=Calls(), host=LiquidHostObject("h",properties:[LiquidHostProperty("v"){local.hit("h");return "H"}])
   var p=try SPParser(source,mode:.lax);let result=try p.parse()
   try require(result.recoveries.count==1 && result.recoveries[0].diagnostic==diagnostic,"wrong bounded recovery diagnostic")
   let value=try await LiquidEngine().renderWithDiagnostics(result.template,context:["1e3":"EX"],hostObjects:[host])
   try require(value.output==expected && local.trace()==expectedCalls && value.diagnostics.isEmpty,"incorrect bounded recovery")
   let recovery=result.recoveries[0]
   rows.append(["kind":"bounded-recovery","source":source,"output":value.output,"trace":local.trace(),"diagnostic":diagnostic,"span":[recovery.span.start.offset,recovery.span.end.offset],"sourceBytes":Array(result.source.bytes[recovery.span.range])])
  }
  do {
   let trace=Calls()
   let named=[LiquidHostObject("h",properties:[LiquidHostProperty("v"){trace.hit("h");return "H"}]), LiquidHostObject("visible",properties:[LiquidHostProperty("v"){trace.hit("visible");return "V"}])]
   var p=try SPParser("{{ h.v() }}{{ visible.v }}",mode:.lax);let result=try p.parse()
   let value=try await LiquidEngine().renderWithDiagnostics(result.template,hostObjects:named)
   try require(value.output=="HV" && trace.trace()==["h","visible"] && value.diagnostics.isEmpty && result.recoveries.count==1,"empty-call neighboring capability trace")
   rows.append(["kind":"call-neighbor","output":value.output,"trace":trace.trace(),"recovery":result.recoveries[0].diagnostic])
  }
  do {
   var p=try SPParser("{{ 'quoted !' ! true }}",mode:.lax);let result=try p.parse()
   let value=try await LiquidEngine().renderWithDiagnostics(result.template)
   try require(value.output=="quoted !" && value.diagnostics.isEmpty && result.recoveries.count==1,"quoted literal ownership changed")
   rows.append(["kind":"quoted-literal","output":value.output,"recovery":result.recoveries[0].diagnostic])
  }
  for stage in ["suffix","validation","rejection","during-space","call-suffix","call-validation","call-rejection","digit-lookahead","digit-validation","digit-rejection","ast-validation"] {
   let gate=Gate(), pad=String(repeating:" ",count:1024)
   let source:String
   switch stage {
   case "rejection":source="{{ h.v ! hidden.v }}"
   case "during-space":source="{{ h.v ! "+pad+"true }}"
   case "call-suffix","call-validation":source="{{ h.v() }}"
   case "call-rejection":source="{{ h.v(hidden.v) }}"
   case "digit-lookahead","digit-validation":source="{{ 123abc }}"
   case "digit-rejection":source="{{ 123abc[hidden.v] }}"
   default:source="{{ h.v ! true }}"
   }
   let task=Task.detached {
    var p=try SPParser(source,mode:.lax,checkpoint:{phase,work in
     if stage=="during-space" && phase == .expression && work >= 512 {gate.reached.signal();gate.resume.wait()}
    },recoveryCheckpoint:{current,_ in
     if current==stage {gate.reached.signal();gate.resume.wait()}
    })
    return try p.parse().work
   }
   let reached=await withCheckedContinuation { (continuation:CheckedContinuation<Bool,Never>) in
    DispatchQueue.global().async {continuation.resume(returning:gate.reached.wait(timeout:.now()+5) == .success)}
   }
   task.cancel();gate.resume.signal();try require(reached,"recovery checkpoint not reached: \(stage)")
   do {_=try await task.value;throw Failure(message:"cancelled parse published AST")}
   catch is CancellationError {rows.append(["kind":"cancellation","stage":stage,"outcome":"CancellationError","publishedAST":false])}
  }
  let backtrackFlag=Flag()
  var speculative=try SPParser("{{ 123 }}",mode:.lax,recoveryCheckpoint:{stage,_ in if stage=="digit-rejection" {backtrackFlag.mark()}})
  let parsed=try speculative.parse()
  try require(backtrackFlag.marked() && parsed.work[3]>=6,"failed alternative work was refunded")
  rows.append(["kind":"failed-alternative","outcome":"output","work":parsed.work,"lookaheadCharged":true])
  let padded="{{ h.v ! "+String(repeating:" ",count:1024)+"true }}"; var found=false
  for ceiling in stride(from:padded.utf8.count*2,to:padded.utf8.count*4,by:16) {
   let flag=Flag(); var candidate=try SPParser(padded,mode:.lax,workCeiling:ceiling,recoveryCheckpoint:{stage,_ in if stage=="suffix" {flag.mark()}})
   do {_=try candidate.parse()} catch LiquidError.limitExceeded("parseWork") {
    if flag.marked() {rows.append(["kind":"exhaustion","outcome":"parseWork","publishedAST":false,"ceiling":ceiling,"work":candidate.observedWork]);found=true;break}
   }
  }
  try require(found,"failed to demonstrate recovery-phase budget exhaustion")
  let digitSource="{{ "+String(repeating:"1",count:1024)+"abc }}"; var digitFound=false
  for ceiling in stride(from:digitSource.utf8.count*2,to:digitSource.utf8.count*4,by:16) {
   let flag=Flag(); var candidate=try SPParser(digitSource,mode:.lax,workCeiling:ceiling,recoveryCheckpoint:{stage,_ in if stage=="digit-lookahead" {flag.mark()}})
   do {_=try candidate.parse()} catch LiquidError.limitExceeded("parseWork") {
    if flag.marked() {rows.append(["kind":"digit-exhaustion","outcome":"parseWork","publishedAST":false,"ceiling":ceiling,"work":candidate.observedWork]);digitFound=true;break}
   }
  }
  try require(digitFound,"failed to demonstrate digit lookahead exhaustion")
  print(String(decoding:try JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]),as:UTF8.self))
 }
}
