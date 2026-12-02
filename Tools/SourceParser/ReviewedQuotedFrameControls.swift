// SPDX-License-Identifier: Apache-2.0
// Execute the twenty source-bound SP03.1e reviewed framing dispositions.
import Foundation
private struct ReviewedFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw ReviewedFailure(message: message) } }
private struct Register: Decodable { let decision: String; let rows: [Case] }
private struct Case: Decodable {
 let id: String; let sourceBytes: [UInt8]; let parserMode: String
 let frameOpeningByte: Int; let unclosedQuoteByte: Int; let ownedSourceEndByte: Int
 let rawComparatorVerdict: String; let reviewedVerdict: String; let swift: Observation
}
private struct Observation: Decodable { let message: String; let line: Int; let scalarColumn: Int; let bytePoint: [Int] }
private final class Trace: @unchecked Sendable {
 private let lock = NSLock(); private var calls: [String] = []
 func hit(_ name: String) { lock.lock(); calls.append(name); lock.unlock() }
 func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return calls }
}
@main struct ReviewedQuotedFrameControls {
 static func main() async throws {
  guard CommandLine.arguments.count == 2 else { throw ReviewedFailure(message: "expected reviewed register") }
  let input = try JSONDecoder().decode(Register.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
  try require(input.decision == "approved" && input.rows.count == 20 && Set(input.rows.map(\.id)).count == 20, "reviewed identity drift")
  var results: [[String: Any]] = []
  for item in input.rows {
   let source = String(decoding: item.sourceBytes, as: UTF8.self)
   try require(Array(source.utf8) == item.sourceBytes && item.parserMode == "strict2" && item.rawComparatorVerdict == "fail" && item.reviewedVerdict == "approved-diagnostic-divergence-not-raw-pass", "fixture policy drift")
   let q = item.unclosedQuoteByte
   try require(item.frameOpeningByte == 0 && item.ownedSourceEndByte == item.sourceBytes.count && q >= 0 && q < item.sourceBytes.count && (item.sourceBytes[q] == 34 || item.sourceBytes[q] == 39), "quote boundary drift")
   try require(item.sourceBytes.enumerated().filter { $0.element == 34 || $0.element == 39 }.map(\.offset) == [q], "quote is not uniquely unclosed")
   let trace = Trace()
   let host = LiquidHostObject("h", properties: [LiquidHostProperty("v") { trace.hit("host"); return "H" }])
   let filter = LiquidFilter("guard_probe") { value, _, _ in trace.hit("filter"); return value }
   let resolver = LiquidTemplateNameResolver(select: { name in trace.hit("resolver"); return name }, missing: { _ in "missing" })
   let engine = try LiquidEngine(filters: [filter])
   var framer = try SPParser(source, mode: .strict2)
   do { _ = try framer.frame(); throw ReviewedFailure(message: "unclosed frame published framing") }
   catch SPFailure.syntax(let reason, let offset) {
    try require(reason == item.swift.message && offset == item.frameOpeningByte && item.swift.bytePoint == [offset, offset], "framing error drift")
   }
   var parser = try SPParser(source, mode: .strict2)
   do {
    let parsed = try parser.parse()
    _ = try await engine.renderWithDiagnostics(parsed.template, hostObjects: [host], partialSources: ["p": "P"], resolver: resolver)
    throw ReviewedFailure(message: "unclosed frame published executable AST")
   } catch LiquidError.syntax(let reason, let line, let column) {
    try require(reason == item.swift.message && line == item.swift.line && column == item.swift.scalarColumn, "syntax diagnostic drift")
   }
   try require(trace.snapshot().isEmpty, "protected source invoked a capability")
   results.append(["id": item.id, "mode": item.parserMode, "frameOpeningByte": item.frameOpeningByte,
                   "unclosedQuoteByte": q, "ownedSourceEndByte": item.ownedSourceEndByte,
                   "diagnostic": item.swift.message, "line": item.swift.line, "column": item.swift.scalarColumn,
                   "framingPublished": false, "publishedAST": false, "capabilityTrace": trace.snapshot(),
                   "rawComparatorVerdict": "fail", "reviewedVerdict": item.reviewedVerdict])
  }
  let trace = Trace()
  let host = LiquidHostObject("h", properties: [LiquidHostProperty("v") { trace.hit("host"); return "H" }])
  let filter = LiquidFilter("guard_probe") { value, _, _ in trace.hit("filter"); return value }
  let engine = try LiquidEngine(filters: [filter])
  var parser = try SPParser("{{ h.v | guard_probe }}", mode: .strict2)
  let result = try parser.parse()
  let output = try await engine.renderWithDiagnostics(result.template, hostObjects: [host])
  try require(output.output == "H" && trace.snapshot() == ["host", "filter"], "independently authorized capabilities failed")
  try Task.checkCancellation()
  print(String(decoding: try JSONSerialization.data(withJSONObject: ["rows": results, "positiveTrace": trace.snapshot()], options: [.sortedKeys]), as: UTF8.self))
 }
}
