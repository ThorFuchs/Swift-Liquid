// SPDX-License-Identifier: Apache-2.0
// Standalone feasibility probe. No parser or public API is changed.
import Foundation
private struct ProbeError: Error { let message: String }
private func require(_ value: Bool, _ why: String) throws { if !value { throw ProbeError(message: why) } }
private struct FrameEvent {
 var kind: UInt8; var flags: UInt8
 var start: Int; var end: Int; var payloadStart: Int; var payloadEnd: Int
}
private final class Counter { var destroyed = 0 }
private final class Token { let counter: Counter; init(_ c: Counter) { counter=c }; deinit { counter.destroyed += 1 } }
private struct OpenBlock: ~Copyable {
 var kind: UInt8; var headerStart: Int; var headerEnd: Int; var body: [Int] = []; let token: Token
 consuming func finish() -> [Int] { body }
}
private func unwind(_ c: Counter) throws {
 var stack = UniqueArray<OpenBlock>()
 for i in 0..<4 { stack.append(OpenBlock(kind:1,headerStart:i,headerEnd:i+1,token:Token(c))) }
 throw ProbeError(message: "intentional unwind")
}
@main struct PrimitiveFunctional {
 static func main() throws {
  var rows: [[String:Any]]=[]
  let bridged = NSString(string: String(repeating:"é-漢-",count:16)) as String
  let values:[(String,String)] = [("short-ascii","hello"),("native-ascii",String(repeating:"abc",count:40)),("unicode","aé漢👩‍💻"),("combining","e\u{301}A\u{308}"),("bridged-nsstring",bridged)]
  for (name,original) in values {
   let expected=Array(original.utf8)
   let contiguous=original.utf8.withContiguousStorageIfAvailable { Array($0) }
   if let contiguous { try require(contiguous==expected,"contiguous bytes: \(name)") }
   let owned=Array(original.utf8),span=owned.span,utf=original.utf8Span.span
   try require(span.count==expected.count && utf.count==expected.count,"count: \(name)")
   for i in expected.indices { try require(span[i]==expected[i] && utf[i]==expected[i],"byte: \(name)") }
   if expected.count >= 2 { let middle=span.extracting(1..<expected.count);try require(middle.count==expected.count-1 && middle[0]==expected[1],"subrange") }
   if expected.count >= 4 {
    let raw=span.bytes, word=raw.load(fromByteOffset:0,as:UInt32.self)
    let manual=UInt32(expected[0]) | UInt32(expected[1]) << 8 | UInt32(expected[2]) << 16 | UInt32(expected[3]) << 24
    try require(UInt32(littleEndian:word)==manual,"raw safe load")
   }
   rows.append(["name":name,"bytes":expected,"contiguousViewReturned":contiguous != nil,"arrayMaterialized":true,"allocationCountObserved":false])
  }
  let event=FrameEvent(kind:1,flags:2,start:3,end:9,payloadStart:4,payloadEnd:8)
  var array:[FrameEvent]=[];var contiguous=ContiguousArray<FrameEvent>();var unique=UniqueArray<FrameEvent>()
  for _ in 0..<512 { array.append(event);contiguous.append(event);unique.append(event) }
  var sum=0;let u=unique.span
  for i in 0..<u.count { sum += array[i].end + contiguous[i].end + u[i].end }
  try require(sum==512*27,"storage traversal")
  let tracker=Counter()
  do {
   var stack=UniqueArray<OpenBlock>()
   stack.append(OpenBlock(kind:1,headerStart:0,headerEnd:5,token:Token(tracker)))
   stack[0].body.append(7)
   stack.append(OpenBlock(kind:2,headerStart:6,headerEnd:9,token:Token(tracker)))
   stack[1].body.append(11)
   let child=stack.removeLast().finish();stack[0].body.append(contentsOf:child)
   let body=stack.removeLast().finish();try require(body==[7,11],"block attachment")
  }
  try require(tracker.destroyed==2,"block destruction")
  let unwindCounter=Counter();do { try unwind(unwindCounter) } catch { }
  try require(unwindCounter.destroyed==4,"error unwinding")
  var fixed:InlineArray<4,UInt8>=[1,2,3,4];fixed[0]=5;try require(fixed[0]==5 && fixed.span.count==4,"inline state")
  var copied=fixed;copied[0]=9;try require(fixed[0]==5 && copied[0]==9,"inline copy isolation")
  var growth:[[String:Any]]=[]
  for count in [16,8192] {
   var aa:[FrameEvent]=[];var cc=ContiguousArray<FrameEvent>();var uu=UniqueArray<FrameEvent>()
   var ga:[Int]=[],gc:[Int]=[],gu:[Int]=[];var ca=aa.capacity,ccap=cc.capacity,cu=uu.capacity
   for _ in 0..<count {
    aa.append(event);cc.append(event);uu.append(event)
    if aa.capacity != ca {ca=aa.capacity;ga.append(ca)}
    if cc.capacity != ccap {ccap=cc.capacity;gc.append(ccap)}
    if uu.capacity != cu {cu=uu.capacity;gu.append(cu)}
   }
   try require(aa.count==cc.count && cc.count==uu.count && uu.count==count,"growth count")
   growth.append(["count":count,"arrayCapacities":ga,"contiguousCapacities":gc,"uniqueCapacities":gu,"capacityChangesAreNotAllocationCounts":true])
  }
  let layouts:[String:Any]=["FrameEvent":["size":MemoryLayout<FrameEvent>.size,"stride":MemoryLayout<FrameEvent>.stride,"alignment":MemoryLayout<FrameEvent>.alignment],"Array":["size":MemoryLayout<[FrameEvent]>.size,"stride":MemoryLayout<[FrameEvent]>.stride,"alignment":MemoryLayout<[FrameEvent]>.alignment],"ContiguousArray":["size":MemoryLayout<ContiguousArray<FrameEvent>>.size,"stride":MemoryLayout<ContiguousArray<FrameEvent>>.stride,"alignment":MemoryLayout<ContiguousArray<FrameEvent>>.alignment],"UniqueArray":["size":MemoryLayout<UniqueArray<FrameEvent>>.size,"stride":MemoryLayout<UniqueArray<FrameEvent>>.stride,"alignment":MemoryLayout<UniqueArray<FrameEvent>>.alignment],"OpenBlock":["size":MemoryLayout<OpenBlock>.size,"stride":MemoryLayout<OpenBlock>.stride,"alignment":MemoryLayout<OpenBlock>.alignment],"Inline4":["size":MemoryLayout<InlineArray<4,UInt8>>.size,"stride":MemoryLayout<InlineArray<4,UInt8>>.stride,"alignment":MemoryLayout<InlineArray<4,UInt8>>.alignment]]
  let spanLayouts:[String:Any] = ["SpanUInt8":["size":MemoryLayout<Span<UInt8>>.size,"stride":MemoryLayout<Span<UInt8>>.stride,"alignment":MemoryLayout<Span<UInt8>>.alignment],"RawSpan":["size":MemoryLayout<RawSpan>.size,"stride":MemoryLayout<RawSpan>.stride,"alignment":MemoryLayout<RawSpan>.alignment],"UTF8Span":["size":MemoryLayout<UTF8Span>.size,"stride":MemoryLayout<UTF8Span>.stride,"alignment":MemoryLayout<UTF8Span>.alignment]]
  let output:[String:Any] = ["strings":rows,"eventCount":512,"eventChecksum":sum,"layouts":layouts,"spanLayouts":spanLayouts,"growth":growth,"inlineCopyIsolation":true,"stackBody":[7,11],"destroyed":tracker.destroyed,"unwindDestroyed":unwindCounter.destroyed,"explicitAllocationCountsAvailable":false]
  print(String(decoding:try JSONSerialization.data(withJSONObject:output,options:[.sortedKeys]),as:UTF8.self))
 }
}
