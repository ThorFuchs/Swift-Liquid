// SPDX-License-Identifier: Apache-2.0
// Qualification-only controls for the instrumented source-admission shadow.
import Foundation
import Synchronization
#if os(Linux)
import Glibc
#else
import Darwin
#endif

final class S31Audit: Sendable {
 struct State { var unrestricted=0; var bytes=0; var fast=0 }
 static let shared=S31Audit()
 private let state=Mutex(State())
 func reset(){state.withLock{$0=State()}}
 func unrestrictedCount(_ source:String)->Int {state.withLock{$0.unrestricted += 1};return source.utf8.count}
 func byte(){state.withLock{$0.bytes += 1}}
 func fast(){state.withLock{$0.fast += 1}}
 func snapshot()->State{state.withLock{$0}}
}

@main struct S31AdmissionControls {
 static func main() throws {
  let native=String(repeating:"é漢",count:8192)
  let bridged=NSString(string:native) as String
  let samples:[(String,String,Int)]=[("empty","",1),("native-at-limit","é漢",5),("native-over","abcde",4),("native-large-over",native,1),("bridged-large-over",bridged,1)]
  var results:[[String:Any]]=[]
  var failures=0
  for (id,source,limit) in samples {
   let contiguous=source.utf8.withContiguousStorageIfAvailable{_ in true} ?? false
   S31Audit.shared.reset();var limits=LiquidLimits.default;limits.sourceBytes=limit
   var outcome="success";var published=false
   do {let p=try SONativeInvocation(text:source,name:"s31",limits:limits,workCeiling:0);_=try p.finish(mode:.strict2);published=true}
   catch LiquidError.limitExceeded(let name){outcome="limit:\(name)"}
   catch {outcome="other:\(error)"}
   let audit=S31Audit.shared.snapshot()
   let expected=source.utf8.count > limit ? "limit:sourceBytes" : "limit:parseWork"
   let valid=outcome == expected && !published && audit.unrestricted == 0 && (contiguous || audit.bytes <= limit+1)
   if !valid {failures += 1}
   results.append(["id":id,"sourceBytes":source.utf8.count,"limit":limit,"contiguous":contiguous,"outcome":outcome,"published":published,"unrestrictedEvaluations":audit.unrestricted,"iteratorBytes":audit.bytes,"fastAccesses":audit.fast,"valid":valid])
  }
  print(String(decoding:try JSONSerialization.data(withJSONObject:["rows":results,"failures":failures],options:[.sortedKeys]),as:UTF8.self))
  if failures != 0 {exit(1)}
 }
}
