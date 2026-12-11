// SPDX-License-Identifier: Apache-2.0
// Test-only matched structural workloads. Timings cover exactly 32 parses.
import Foundation
private struct WorkloadFailure: Error {}
@main struct StructuralWorkload {
 static func main() async throws {
  guard CommandLine.arguments.count == 4, let size = Int(CommandLine.arguments[3]), (0...131072).contains(size) else { throw WorkloadFailure() }
  let variant = CommandLine.arguments[1], kind = CommandLine.arguments[2]
  let source: String, expected: String
  let open = "{% if true %}", close = "{% endif %}"
  switch kind {
  case "text":
   source = String(repeating: "x", count: size); expected = source
  case "single":
   let body = String(repeating: "x", count: size); source = open + body + close; expected = body
  case "fixed-blocks":
   guard [16, 64, 256].contains(size) else { throw WorkloadFailure() }
   let total = 16384, overhead = (open + close).utf8.count * size
   guard overhead <= total else { throw WorkloadFailure() }
   let bodyBytes = total - overhead, base = bodyBytes / size, remainder = bodyBytes % size
   source = (0..<size).map { open + String(repeating: "x", count: base + ($0 < remainder ? 1 : 0)) + close }.joined()
   expected = String(repeating: "x", count: bodyBytes)
   guard source.utf8.count == total else { throw WorkloadFailure() }
  case "fixed-count":
   let body = String(repeating: "x", count: size)
   source = String(repeating: open + body + close, count: 16); expected = String(repeating: body, count: 16)
  case "wide":
   source = "{% if false %}x" + String(repeating: "{% elsif false %}x", count: size) + "{% else %}z{% endif %}"; expected = "z"
  case "nested":
   source = String(repeating: open, count: size) + "x" + String(repeating: close, count: size); expected = "x"
  default: throw WorkloadFailure()
  }
  var counts: [String: Int] = [:], work: [Int] = [], frames = 0, astNodes = 0
  let template: LiquidTemplate
  if variant == "oracle" { template = try LiquidTemplate(source, syntaxMode: .strict2) }
  else if variant == "combined" {
   #if COUNTS
   StructuralCounters.shared.reset()
   #endif
   var parser = try SPParser(source, mode: .strict2); let result = try parser.parse()
   #if COUNTS
   counts = StructuralCounters.shared.snapshot()
   #endif
   template = result.template; work = result.work; frames = result.frames.count
   var pending = [template.ast]
   while let node = pending.popLast() { astNodes += 1; pending.append(contentsOf: node.children) }
  } else { throw WorkloadFailure() }
  let output = try await LiquidEngine().render(template)
  guard output == expected else { throw WorkloadFailure() }
  let start = DispatchTime.now().uptimeNanoseconds
  for _ in 0..<32 {
   if variant == "oracle" { _ = try LiquidTemplate(source, syntaxMode: .strict2) }
   else { var parser = try SPParser(source, mode: .strict2); _ = try parser.parse() }
  }
  let elapsed = DispatchTime.now().uptimeNanoseconds - start
  let row: [String: Any] = ["variant": variant, "kind": kind, "size": size, "sourceBytes": source.utf8.count,
    "outputBytes": output.utf8.count, "iterations": 32, "elapsedNanoseconds": elapsed,
    "work": work, "frames": frames, "astNodes": astNodes, "counters": counts]
  print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self))
 }
}
