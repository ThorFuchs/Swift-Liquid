// SPDX-License-Identifier: Apache-2.0
// Same-module standalone probe using Swift-Liquid's existing semantic AST.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
private struct BenchFailure: Error {}
@inline(never) private func buildDirect(_ n:Int) -> Int {
 var body:[ASTNode]=[]
 for _ in 0..<n {body.append(.text("x"))}
 let node=ASTNode.if(condition:.literal(.boolean(true)),then:body,elsif:[],else:nil)
 let root=ASTNode.template([node]);guard case .template(let children)=root,case .if(_,let actual,_,_,_)=children[0] else {return -1}
 return actual.count
}
@inline(never) private func buildUniqueThenConvert(_ n:Int) -> Int {
 var temporary=UniqueArray<ASTNode>()
 for _ in 0..<n {temporary.append(.text("x"))}
 var body:[ASTNode]=[];body.reserveCapacity(n);let span=temporary.span
 for i in 0..<span.count {body.append(span[i])}
 let node=ASTNode.if(condition:.literal(.boolean(true)),then:body,elsif:[],else:nil)
 let root=ASTNode.template([node]);guard case .template(let children)=root,case .if(_,let actual,_,_,_)=children[0] else {return -1}
 return actual.count
}
@inline(never) private func buildDeep(_ n:Int) -> Int {
 var node=ASTNode.text("x")
 for _ in 0..<n {node = .if(condition:.literal(.boolean(true)),then:[node],elsif:[],else:nil)}
 var count=0;var stack=[node]
 while let value=stack.popLast() {count += 1;if case .if(_,let body,_,_,_)=value {stack.append(contentsOf:body)}}
 return count
}
@main struct ASTBodyBench {
 static func main() throws {
  guard CommandLine.arguments.count==4,let n=Int(CommandLine.arguments[2]),let iterations=Int(CommandLine.arguments[3]),n>0,n<=8192,iterations>0,iterations<=10000 else {throw BenchFailure()}
  let kind=CommandLine.arguments[1];if kind=="deep" && n>256 {throw BenchFailure()}
  func run() throws -> Int { switch kind {case "direct":buildDirect(n);case "unique-convert":buildUniqueThenConvert(n);case "deep":buildDeep(n);default:throw BenchFailure()} }
  let expected=kind=="deep" ? n+1:n;guard try run()==expected else {throw BenchFailure()}
  let start=DispatchTime.now().uptimeNanoseconds;var sum=0
  for _ in 0..<iterations {sum += try run()}
  let elapsed=DispatchTime.now().uptimeNanoseconds-start;guard sum==expected*iterations else {throw BenchFailure()}
  var usage=rusage()
  #if os(Linux)
  _=getrusage(Int32(RUSAGE_SELF.rawValue),&usage);let unit="KiB"
  #else
  _=getrusage(RUSAGE_SELF,&usage);let unit="bytes"
  #endif
  print(String(decoding:try JSONSerialization.data(withJSONObject:["kind":kind,"count":n,"iterations":iterations,"checksum":sum,"elapsedNanoseconds":elapsed,"maxRSS":usage.ru_maxrss,"maxRSSUnit":unit],options:[.sortedKeys]),as:UTF8.self))
 }
}
