// SPDX-License-Identifier: Apache-2.0
// Qualification-only controls for terminal syntax boundaries and errors.
import Foundation
private struct TerminalBoundaryFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw TerminalBoundaryFailure(message: message) } }
private final class TerminalGate: @unchecked Sendable { let reached = DispatchSemaphore(value: 0); let resume = DispatchSemaphore(value: 0) }
private final class TerminalFlag: @unchecked Sendable {
    private let lock = NSLock(); private var flag = false
    func mark() { lock.lock(); flag = true; lock.unlock() }
    func observed() -> Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
@main struct TerminalBoundaryControls {
    static func main() async throws {
        var rows: [[String: Any]] = []
        for (source, expected) in [("{{ 1.5 }}", "1.5"), ("{{ (1..3) | join: ',' }}", "1,2,3"),
                                   ("{{ 'abc' | append: \"x\" | append: \"q\" }}", "abcxq")] {
            var parser = try SPParser(source, mode: .lax)
            let result = try parser.parse()
            let rendered = try await LiquidEngine().renderWithDiagnostics(result.template)
            try require(rendered.output == expected && rendered.diagnostics.isEmpty && result.recoveries.isEmpty,
                        "valid neighboring syntax changed")
            rows.append(["kind": "valid", "source": source, "output": rendered.output, "recoveryCount": result.recoveries.count])
        }
        for source in ["{{ 1.foo }}", "{{ 1 . }}", "{{ 'abc' | append: \"x\" \"q\" }}"] {
            var parser = try SPParser(source, mode: .lax)
            do { _ = try parser.parse(); throw TerminalBoundaryFailure(message: "unclassified suffix published an AST") }
            catch SPFailure.unsupported(let reason, let offset) {
                rows.append(["kind": "unclassified", "source": source, "outcome": "unsupported", "reason": reason,
                             "offset": offset, "publishedAST": false])
            }
        }
        let source = "{{ " + String(repeating: " ", count: 1024) + "1. }}"
        let gate = TerminalGate()
        let task = Task.detached {
            var parser = try SPParser(source, mode: .lax, checkpoint: { phase, work in
                if phase == .expression && work >= 512 { gate.reached.signal(); gate.resume.wait() }
            })
            return try parser.parse().work
        }
        let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async { continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success) }
        }
        task.cancel(); gate.resume.signal(); try require(reached, "cancellation checkpoint not reached")
        do { _ = try await task.value; throw TerminalBoundaryFailure(message: "cancelled parse published AST") }
        catch is CancellationError { rows.append(["kind": "cancellation", "outcome": "CancellationError", "publishedAST": false]) }
        let flag = TerminalFlag()
        let ceiling = source.utf8.count * 2 + 512
        do {
            var parser = try SPParser(source, mode: .lax, workCeiling: ceiling, checkpoint: { phase, work in
                if phase == .expression && work >= 256 { flag.mark() }
            })
            _ = try parser.parse()
            throw TerminalBoundaryFailure(message: "work exhaustion published AST")
        } catch LiquidError.limitExceeded("parseWork") {
            try require(flag.observed(), "work exhaustion did not reach expression parsing")
            rows.append(["kind": "exhaustion", "outcome": "parseWork", "ceiling": ceiling, "publishedAST": false])
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]), as: UTF8.self))
    }
}
