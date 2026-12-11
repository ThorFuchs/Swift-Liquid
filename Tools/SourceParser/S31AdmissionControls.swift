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
 struct State { var unrestricted=0; var bytes=0; var fast=0; var forceSlow=false; var cancelAt:Int? }
 static let shared=S31Audit()
 private let state=Mutex(State())
 func reset(forceSlow:Bool=false,cancelAt:Int?=nil){state.withLock{$0=State(forceSlow:forceSlow,cancelAt:cancelAt)}}
 func unrestrictedCount(_ source:String)->Int {state.withLock{$0.unrestricted += 1};return source.utf8.count}
 func byte(){let cancel=state.withLock{state in state.bytes += 1; return state.cancelAt == state.bytes};if cancel {withUnsafeCurrentTask{$0?.cancel()}}}
 func fast(){state.withLock{$0.fast += 1}}
 func forceSlow()->Bool{state.withLock{$0.forceSlow}}
 func snapshot()->State{state.withLock{$0}}
}

@main struct S31AdmissionControls {
 static func main() async throws {
  let native=String(repeating:"é漢",count:8192)
  let bridged=NSString(string:native) as String
  let samples:[(String,String,Int,Bool)]=[("empty","",1,false),("native-at-limit","é漢",5,false),("native-over","abcde",4,false),("native-large-over",native,1,false),("bridged-large-over",bridged,1,false),("forced-native-at-limit","é漢",5,true),("forced-native-over",native,1,true),("forced-max-limit","é漢",Int.max,true)]
  var results:[[String:Any]]=[]
  var failures=0
  for (id,source,limit,forced) in samples {
   let contiguous=source.utf8.withContiguousStorageIfAvailable{_ in true} ?? false
   S31Audit.shared.reset(forceSlow:forced);var limits=LiquidLimits.default;limits.sourceBytes=limit
   var outcome="success";var published=false
   do {let p=try SONativeInvocation(text:source,name:"s31",limits:limits,workCeiling:0);_=try p.finish(mode:.strict2);published=true}
   catch LiquidError.limitExceeded(let name){outcome="limit:\(name)"}
   catch {outcome="other:\(error)"}
   let audit=S31Audit.shared.snapshot()
   let expected=source.utf8.count > limit ? "limit:sourceBytes" : "limit:parseWork"
   let bounded=audit.bytes <= limit || (limit != Int.max && audit.bytes == limit+1)
   let usedExpectedPath = !forced || (audit.fast == 0 && audit.bytes == min(source.utf8.count,limit == Int.max ? limit : limit+1))
   let valid=outcome == expected && !published && audit.unrestricted == 0 && bounded && usedExpectedPath
   if !valid {failures += 1}
   results.append(["id":id,"sourceBytes":source.utf8.count,"limit":limit,"contiguous":contiguous,"forcedSlow":forced,"outcome":outcome,"published":published,"unrestrictedEvaluations":audit.unrestricted,"iteratorBytes":audit.bytes,"fastAccesses":audit.fast,"valid":valid])
  }
  let cancellation=await Task { () -> String in
   S31Audit.shared.reset(forceSlow:true,cancelAt:256)
   do {let p=try SONativeInvocation(text:native,name:"cancel",limits:.default,workCeiling:0);_=try p.finish(mode:.strict2);return "success"}
   catch is CancellationError {return "CancellationError"}
   catch {return "other:\(error)"}
  }.value
  let cancelBytes=S31Audit.shared.snapshot().bytes
  if cancellation != "CancellationError" || cancelBytes != 256 {failures += 1}
  print(String(decoding:try JSONSerialization.data(withJSONObject:["rows":results,"cancellation":cancellation,"cancellationBytes":cancelBytes,"failures":failures],options:[.sortedKeys]),as:UTF8.self))
  if failures != 0 {exit(1)}
 }
}
