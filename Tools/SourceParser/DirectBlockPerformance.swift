// Qualification-only identical-source conditional block parsing workloads.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
@main struct BlockPerformance {
 static func main() async throws {
  guard CommandLine.arguments.count==3 else {exit(2)}
  let variant=CommandLine.arguments[1],kind=CommandLine.arguments[2]
  let source:String,expected:String
  switch kind {
  case "independent":source=String(repeating:"{% if true %}x{% endif %}",count:256);expected=String(repeating:"x",count:256)
  case "wide64":source="{% if false %}x"+String(repeating:"{% elsif false %}x",count:64)+"{% else %}z{% endif %}";expected="z"
  case "wide256":source="{% if false %}x"+String(repeating:"{% elsif false %}x",count:256)+"{% else %}z{% endif %}";expected="z"
  case "nested":source=String(repeating:"{% if true %}",count:32)+"x"+String(repeating:"{% endif %}",count:32);expected="x"
  case "long-body":source="{% if true %}"+String(repeating:"x",count:65536)+"{% endif %}";expected=String(repeating:"x",count:65536)
  default:exit(2)
  }
  func parse() throws -> LiquidTemplate {
   if variant=="oracle" {return try LiquidTemplate(source,syntaxMode:.strict2)}
   if variant=="direct" {var p=try SPParser(source,mode:.strict2);return try p.parseDirect().template}
   if variant=="native" {let invocation=try SONativeInvocation(text:source,name:"root",limits:.default);return try invocation.finish(mode:.strict2).template}
   guard variant=="combined" else {throw Failure()}
   var p=try SPParser(source,mode:.strict2);return try p.parse().template
  }
  let template=try parse();let output=try await LiquidEngine().render(template)
  guard output==expected else {throw Failure()}
  let iterations=32,start=DispatchTime.now().uptimeNanoseconds
  for _ in 0..<iterations {_ = try parse()}
  let elapsed=DispatchTime.now().uptimeNanoseconds-start
  var usage=rusage()
  #if os(Linux)
  let status=getrusage(Int32(RUSAGE_SELF.rawValue),&usage);let unit="KiB"
  #else
  let status=getrusage(RUSAGE_SELF,&usage);let unit="bytes"
  #endif
  guard status==0 else {throw Failure()}
  let row:[String:Any]=["variant":variant,"kind":kind,"sourceBytes":source.utf8.count,"iterations":iterations,"outputBytes":output.utf8.count,"elapsedNanoseconds":elapsed,"maxRSS":usage.ru_maxrss,"maxRSSUnit":unit]
  print(String(decoding:try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]),as:UTF8.self))
 }
 struct Failure:Error{}
}
