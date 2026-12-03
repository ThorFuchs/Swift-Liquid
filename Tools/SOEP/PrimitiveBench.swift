// SPDX-License-Identifier: Apache-2.0
// Optimized, standalone primitive measurements. Not a parser benchmark.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
private struct Event { var kind: UInt8; var flags: UInt8; var start: Int; var end: Int; var payloadStart: Int; var payloadEnd: Int }
private struct CopyBlock { var header: Int; var body: [Int] = [] }
private struct OwnedBlock: ~Copyable { var header: Int; var body: [Int] = []; consuming func finish() -> [Int] { body } }
private struct Failure: Error { let message: String }
@inline(never) private func eventsArray(_ n:Int,_ seed:Int,_ reserve:Bool) -> Int {
 var a:[Event]=[];if reserve {a.reserveCapacity(n)}
 for i in 0..<n {let s=i+seed;a.append(Event(kind:1,flags:0,start:s,end:s+1,payloadStart:s,payloadEnd:s+1))}
 if n>0 {a[n/2].flags=1};var sum=0;let span=a.span
 for i in 0..<span.count {let x=span[i];sum += x.start+x.end+Int(x.flags)};return sum
}
@inline(never) private func eventsContiguous(_ n:Int,_ seed:Int,_ reserve:Bool) -> Int {
 var a=ContiguousArray<Event>();if reserve {a.reserveCapacity(n)}
 for i in 0..<n {let s=i+seed;a.append(Event(kind:1,flags:0,start:s,end:s+1,payloadStart:s,payloadEnd:s+1))}
 if n>0 {a[n/2].flags=1};var sum=0;let span=a.span
 for i in 0..<span.count {let x=span[i];sum += x.start+x.end+Int(x.flags)};return sum
}
@inline(never) private func eventsUnique(_ n:Int,_ seed:Int,_ reserve:Bool) -> Int {
 var a=UniqueArray<Event>();if reserve {a.reserveCapacity(n)}
 for i in 0..<n {let s=i+seed;a.append(Event(kind:1,flags:0,start:s,end:s+1,payloadStart:s,payloadEnd:s+1))}
 if n>0 {a[n/2].flags=1};var sum=0;let span=a.span
 for i in 0..<span.count {let x=span[i];sum += x.start+x.end+Int(x.flags)};return sum
}
@inline(never) private func sourceDirect(_ s: borrowing String) -> Int {var v=0;for x in s.utf8 {v += Int(x)};return v}
@inline(never) private func sourceUTF8Span(_ s: borrowing String) -> Int {var v=0;let span=s.utf8Span.span;for i in 0..<span.count {v += Int(span[i])};return v}
@inline(never) private func sourceMaterialized(_ s: borrowing String) -> Int {let a=Array(s.utf8);let span=a.span;var v=0;for i in 0..<span.count {v += Int(span[i])};return v}
@inline(never) private func sourceSpan(_ a: borrowing [UInt8]) -> Int {let span=a.span;var v=0;for i in 0..<span.count {v += Int(span[i])};return v}
@inline(never) private func sourceUTF8Count(_ s: borrowing String) -> Int { s.utf8.count }
@inline(never) private func sourceViewCount(_ s: borrowing String) -> Int { s.utf8Span.span.count }
@inline(never) private func blocksArray(_ n:Int,_ seed:Int) -> Int {
 var a:[CopyBlock]=[];var total=0
 for i in 0..<n {a.append(CopyBlock(header:i+seed));a[a.count-1].body.append(i+seed);if a.count==16 {let x=a.removeLast();let sum=x.body.reduce(x.header,+);if a.isEmpty {total += sum} else {a[a.count-1].body.append(sum)}}}
 while !a.isEmpty {let x=a.removeLast();let sum=x.body.reduce(x.header,+);if a.isEmpty {total += sum} else {a[a.count-1].body.append(sum)}};return total
}
@inline(never) private func blocksUnique(_ n:Int,_ seed:Int) -> Int {
 var a=UniqueArray<OwnedBlock>();var total=0
 for i in 0..<n {a.append(OwnedBlock(header:i+seed));a[a.count-1].body.append(i+seed);if a.count==16 {let x=a.removeLast();let h=x.header;let body=x.finish();let sum=body.reduce(h,+);if a.isEmpty {total += sum} else {a[a.count-1].body.append(sum)}}}
 while !a.isEmpty {let x=a.removeLast();let h=x.header;let body=x.finish();let sum=body.reduce(h,+);if a.isEmpty {total += sum} else {a[a.count-1].body.append(sum)}};return total
}
@inline(never) private func scalarMarkers(_ n:Int,_ seed:Int)->Int {var count=0;for i in 0..<n {let b=UInt8(truncatingIfNeeded:i+seed);if b==123 || b==125 || b==37 || b==35 {count += 1}};return count}
@inline(never) private func inlineMarkers(_ n:Int,_ seed:Int)->Int {let markers:InlineArray<4,UInt8>=[123,125,37,35];var count=0;for i in 0..<n {let b=UInt8(truncatingIfNeeded:i+seed);if b==markers[0] || b==markers[1] || b==markers[2] || b==markers[3] {count += 1}};return count}
@main struct PrimitiveBench {
 static func main() throws {
  guard CommandLine.arguments.count==5,let n=Int(CommandLine.arguments[2]),let iterations=Int(CommandLine.arguments[3]),let seed=Int(CommandLine.arguments[4]),n>0,n<=65536,iterations>0,iterations<=10000,seed>=0,seed<100 else {throw Failure(message:"invalid input")}
  let kind=CommandLine.arguments[1]
  let shape=seed%5
  let source:String
  if kind.hasPrefix("source-") {
   switch shape {
   case 0: source="hello"
   case 1: source=String(repeating:"ascii",count:n)
   case 2: source=String(repeating:"aé漢👩‍💻",count:n)
   case 3: source=String(repeating:"e\u{301}A\u{308}",count:n)
   default: source=NSString(string:String(repeating:"é-漢-",count:n)) as String
   }
  } else { source="" }
  let bytes=Array(source.utf8);let byteSum=bytes.reduce(0){$0+Int($1)}
  let contiguousAvailable=source.utf8.withContiguousStorageIfAvailable { _ in true } ?? false
  func run() throws -> Int {
   switch kind {
   case "array-growth":eventsArray(n,seed,false)
   case "array-reserved":eventsArray(n,seed,true)
   case "contiguous-growth":eventsContiguous(n,seed,false)
   case "contiguous-reserved":eventsContiguous(n,seed,true)
   case "unique-growth":eventsUnique(n,seed,false)
   case "unique-reserved":eventsUnique(n,seed,true)
   case "source-direct":sourceDirect(source)
   case "source-utf8span":sourceUTF8Span(source)
   case "source-materialized":sourceMaterialized(source)
   case "source-span":sourceSpan(bytes)
   case "source-count":sourceUTF8Count(source)
   case "source-view-count":sourceViewCount(source)
   case "blocks-array":blocksArray(n,seed)
   case "blocks-unique":blocksUnique(n,seed)
   case "markers-scalar":scalarMarkers(n,seed)
   case "markers-inline":inlineMarkers(n,seed)
   default:throw Failure(message:"unknown case")
   }
  }
  let expected:Int
  if kind=="source-count" || kind=="source-view-count" {expected=bytes.count}
  else if kind.hasPrefix("source-") {expected=byteSum}
  else if kind.hasPrefix("blocks-") {expected=n*(n-1)+2*n*seed}
  else if kind.hasPrefix("markers-") {expected=(0..<n).reduce(0){ c,i in let b=UInt8(truncatingIfNeeded:i+seed);return c+([UInt8(123),125,37,35].contains(b) ? 1:0) }}
  else {expected=n*(n-1)+n*(2*seed+1)+1}
  guard try run()==expected else {throw Failure(message:"checksum mismatch before timing")}
  let start=DispatchTime.now().uptimeNanoseconds;var sum=0
  for _ in 0..<iterations {sum += try run()}
  let elapsed=DispatchTime.now().uptimeNanoseconds-start
  guard sum==expected*iterations else {throw Failure(message:"checksum mismatch after timing")}
  var usage=rusage()
  #if os(Linux)
  _=getrusage(Int32(RUSAGE_SELF.rawValue),&usage);let unit="KiB"
  #else
  _=getrusage(RUSAGE_SELF,&usage);let unit="bytes"
  #endif
  let row:[String:Any]=["kind":kind,"count":n,"iterations":iterations,"seed":seed,"checksum":sum,"elapsedNanoseconds":elapsed,"maxRSS":usage.ru_maxrss,"maxRSSUnit":unit,"sourceBytes":bytes.count,"sourceShape":shape,"contiguousViewReturned":contiguousAvailable]
  print(String(decoding:try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]),as:UTF8.self))
 }
}
