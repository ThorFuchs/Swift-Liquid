// SPDX-License-Identifier: Apache-2.0
// Synchronized controls for inert diagnostic-only scanning of owned headers.
import Foundation
private struct PriorityFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw PriorityFailure(message: message) } }
private final class PriorityGate: @unchecked Sendable { let reached = DispatchSemaphore(value: 0); let resume = DispatchSemaphore(value: 0) }
private final class PriorityFlag: @unchecked Sendable {
 private let lock = NSLock(); private var value = false
 func mark() { lock.lock(); value = true; lock.unlock() }
 func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}
@main struct ConditionalPriorityControls {
 static func main() async throws {
  var rows: [[String: Any]] = []
  for mode: LiquidSyntaxMode in [.strict, .strict2] {
   let source = "{% if x y " + String(repeating: "z", count: 8192) + " @ hidden.v %}{{ hidden.v }}{% endif %}"
   let gate = PriorityGate()
   let task = Task.detached {
    var p = try SPParser(source, mode: mode, checkpoint: { phase, count in
     if phase.label == "expression" && count >= 512 { gate.reached.signal(); gate.resume.wait() }
    })
    return try p.parse().work
   }
   let reached = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
    DispatchQueue.global().async { c.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success) }
   }
   task.cancel(); gate.resume.signal(); try require(reached, "diagnostic scan checkpoint was not reached")
   do { _ = try await task.value; throw PriorityFailure(message: "cancelled parse published AST") }
   catch is CancellationError { rows.append(["mode": mode.rawValue, "kind": "cancellation", "outcome": "CancellationError", "publishedAST": false]) }
   var complete = try SPParser(source, mode: mode)
   do { _ = try complete.parse(); throw PriorityFailure(message: "invalid source published AST") }
   catch LiquidError.syntax(let reason, _, _) { try require(reason == "Unexpected character @", "wrong lexical error") }
   let total = complete.observedWork.reduce(0, +); let seen = PriorityFlag()
   var limited = try SPParser(source, mode: mode, workCeiling: total - 100, checkpoint: { phase, count in
    if phase.label == "expression" && count >= 512 { seen.mark() }
   })
   do { _ = try limited.parse(); throw PriorityFailure(message: "exhausted parse published AST") }
   catch LiquidError.limitExceeded("parseWork") {
    try require(seen.get(), "work limit did not reach diagnostic scan")
    rows.append(["mode": mode.rawValue, "kind": "exhaustion", "outcome": "parseWork", "publishedAST": false, "ceiling": total - 100])
   }
   let quoted = "{% if x y == '" + String(repeating: "@", count: 8192) + "' %}{{ hidden.v }}{% endif %}"
   var protected = try SPParser(quoted, mode: mode)
   do { _ = try protected.parse(); throw PriorityFailure(message: "invalid quoted header published AST") }
   catch LiquidError.syntax(let reason, _, _) {
    try require(reason == "Expected end_of_string but found id", "quoted text affected lexical diagnosis")
    rows.append(["mode": mode.rawValue, "kind": "quoted", "outcome": "syntax", "publishedAST": false, "reason": reason])
   }
  }
  print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]), as: UTF8.self))
 }
}
