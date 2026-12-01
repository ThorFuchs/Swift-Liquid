// SPDX-License-Identifier: Apache-2.0
// Qualification-only controls. Branch output is independently parsed and
// attached after condition validation; this is not block-parser qualification.
import Foundation
private struct AdjacentFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws { if !value { throw AdjacentFailure(message: message) } }
private final class Trace: @unchecked Sendable {
    private let lock = NSLock(); private var entries: [String] = []
    func hit(_ name: String) { lock.lock(); entries.append(name); lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return entries }
}
private final class Gate: @unchecked Sendable { let reached = DispatchSemaphore(value: 0); let resume = DispatchSemaphore(value: 0) }
private extension LiquidTemplate {
    init(testAst: ASTNode, original: String, mode: LiquidSyntaxMode) {
        self.ast = testAst
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = .standard
    }
}
@main struct AdjacentCapabilityControls {
    static func main() async throws {
        var rows: [[String: Any]] = []
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (condition, expected, wanted) in [("left.v==right.v", "B", ["left","right","body"]),
                                                   ("left.v!=right.v", "E", ["left","right","other"]),
                                                   ("true or left.v==right.v", "B", ["body"])] {
                let trace = Trace()
                let hosts = [LiquidHostObject("left", properties: [LiquidHostProperty("v") { trace.hit("left"); return "v" }]),
                             LiquidHostObject("right", properties: [LiquidHostProperty("v") { trace.hit("right"); return "v" }]),
                             LiquidHostObject("body", properties: [LiquidHostProperty("v") { trace.hit("body"); return "B" }]),
                             LiquidHostObject("other", properties: [LiquidHostProperty("v") { trace.hit("other"); return "E" }])]
                let source = "{% if \(condition) %}"
                var parser = try SPParser(source, mode: mode)
                let conditionResult = try parser.conditionHarness()
                guard case .template(let nodes) = conditionResult.template.ast, nodes.count == 1,
                      case .if(let expression, _, _, _, let location) = nodes[0] else { throw AdjacentFailure(message: "condition AST") }
                var bodyParser = try SPParser("{{ body.v }}", mode: mode)
                var otherParser = try SPParser("{{ other.v }}", mode: mode)
                guard case .template(let body) = try bodyParser.parse().template.ast,
                      case .template(let other) = try otherParser.parse().template.ast else { throw AdjacentFailure(message: "body AST") }
                let ast = ASTNode.template([.if(condition: expression, then: body, elsif: [], else: other, location: location)])
                let template = LiquidTemplate(testAst: ast, original: source, mode: mode)
                let output = try await LiquidEngine().renderWithDiagnostics(template, hostObjects: hosts)
                try require(output.output == expected && output.diagnostics.isEmpty && trace.snapshot() == wanted, "capability trace")
                rows.append(["mode": mode.rawValue, "condition": condition, "output": output.output,
                             "trace": trace.snapshot(), "bodyProvenance": "separately source-parsed and attached after condition validation"])
            }
            for condition in ["+left.v==right.v", ".left.v==right.v", "left.v!==right.v", "left.v=="] {
                let trace = Trace()
                var parser = try SPParser("{% if \(condition) %}", mode: mode)
                do { _ = try parser.conditionHarness(); throw AdjacentFailure(message: "malformed condition published AST") }
                catch SPFailure.unsupported { }
                catch LiquidError.syntax { }
                try require(trace.snapshot().isEmpty, "rejected condition called a host")
                rows.append(["mode": mode.rawValue, "condition": condition, "publishedAST": false, "trace": trace.snapshot()])
            }
        }
        let source = "{% if " + String(repeating: " ", count: 1024) + "1==1 %}"
        let gate = Gate()
        let task = Task.detached {
            var parser = try SPParser(source, mode: .lax, checkpoint: { phase, work in
                if phase == .expression && work >= 512 { gate.reached.signal(); gate.resume.wait() }
            })
            return try parser.conditionHarness().work
        }
        let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async { continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success) }
        }
        task.cancel(); gate.resume.signal(); try require(reached, "expression cancellation checkpoint not reached")
        do { _ = try await task.value; throw AdjacentFailure(message: "cancelled parse published AST") }
        catch is CancellationError { rows.append(["kind": "cancellation", "outcome": "CancellationError", "publishedAST": false]) }
        do {
            var parser = try SPParser(source, mode: .lax, workCeiling: source.utf8.count * 2 + 512)
            _ = try parser.conditionHarness(); throw AdjacentFailure(message: "work exhaustion published AST")
        } catch LiquidError.limitExceeded("parseWork") {
            rows.append(["kind": "exhaustion", "outcome": "parseWork", "publishedAST": false])
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]), as: UTF8.self))
    }
}
