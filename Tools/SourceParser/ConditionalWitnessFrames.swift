// SPDX-License-Identifier: Apache-2.0
// Inspect lexical frame ownership independently of expression projection.
import Foundation
private struct Input: Decodable { let rows: [Case] }
private struct Case: Decodable { let id: String; let mode: String; let sourceBytes: [UInt8] }
private struct WitnessFailure: Error {}
@main struct ConditionalWitnessFrames {
 static func main() throws {
  guard CommandLine.arguments.count == 2 else { throw WitnessFailure() }
  let input = try JSONDecoder().decode(Input.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
  guard input.rows.count == 6, Set(input.rows.map(\.id)).count == 6 else { throw WitnessFailure() }
  var results: [[String: Any]] = []
  for item in input.rows {
   guard let mode = LiquidSyntaxMode(rawValue: item.mode) else { throw WitnessFailure() }
   let source = String(decoding: item.sourceBytes, as: UTF8.self)
   guard Array(source.utf8) == item.sourceBytes else { throw WitnessFailure() }
   var parser = try SPParser(source, mode: mode)
   let document = try parser.frame()
   let frames: [[String: Any]] = document.frames.map { frame in
    ["kind": frame.kind, "span": [frame.span.start.offset, frame.span.end.offset],
     "body": [frame.body.start.offset, frame.body.end.offset],
     "parent": frame.parent as Any? ?? NSNull(), "executable": frame.executable]
   }
   let expressions: [[String: Any]] = document.frames.compactMap { frame in
    guard ["if", "unless", "elsif"].contains(frame.kind) else { return nil }
    let body = frame.body.range
    var i = body.lowerBound
    while i < body.upperBound && [9, 10, 13, 32].contains(item.sourceBytes[i]) { i += 1 }
    let name = Array(frame.kind.utf8)
    guard body.upperBound - i >= name.count && Array(item.sourceBytes[i..<(i + name.count)]) == name else { return nil }
    i += name.count
    while i < body.upperBound && [9, 10, 13, 32].contains(item.sourceBytes[i]) { i += 1 }
    var end = body.upperBound
    while end > i && [9, 10, 13, 32].contains(item.sourceBytes[end - 1]) { end -= 1 }
    return ["directive": frame.kind, "span": [i, end], "sourceBytes": Array(item.sourceBytes[i..<end])]
   }
   results.append(["id": item.id, "mode": item.mode, "sourceBytes": item.sourceBytes,
                   "frames": frames, "expressionSpans": expressions, "work": parser.observedWork])
  }
  try Task.checkCancellation()
  print(String(decoding: try JSONSerialization.data(withJSONObject: ["rows": results], options: [.sortedKeys]), as: UTF8.self))
 }
}
