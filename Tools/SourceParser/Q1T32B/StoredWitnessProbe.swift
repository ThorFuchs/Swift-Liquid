//
// SPDX-License-Identifier: Apache-2.0
// Test-only Q1-T32B controls. Reads the retained source bytes verbatim.
//

import Foundation

private struct ProbeFailure: Error, CustomStringConvertible {
    let description: String
}

private func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw ProbeFailure(description: message) }
}

private func json(_ value: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

private final class Gate: @unchecked Sendable {
    let reached = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
}

@main
private struct StoredWitnessProbe {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("Q1-T32B probe failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.count >= 4,
              let mode = LiquidSyntaxMode(rawValue: arguments[1]),
              let nestingDepth = Int(arguments[2]) else {
            throw ProbeFailure(description: "usage: probe <path> <lax|strict|strict2> <capacity> <verify|cancel> [value]")
        }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: arguments[0]))
        guard let source = String(data: bytes, encoding: .utf8),
              Data(source.utf8) == bytes else {
            throw ProbeFailure(description: "retained witness is not round-trip UTF-8")
        }
        try require(bytes.count == 390, "retained witness byte count changed")
        switch arguments[3] {
        case "verify":
            let ceiling = arguments.count > 4 ? Int(arguments[4]) : nil
            try await verify(source, mode: mode, nestingDepth: nestingDepth, ceiling: ceiling)
        case "cancel":
            guard arguments.count == 5, let work = Int(arguments[4]) else {
                throw ProbeFailure(description: "cancel requires a work checkpoint")
            }
            try await cancel(source, mode: mode, nestingDepth: nestingDepth, work: work)
        default:
            throw ProbeFailure(description: "unknown operation")
        }
    }

    private static func verify(_ source: String, mode: LiquidSyntaxMode,
                               nestingDepth: Int, ceiling: Int?) async throws {
        var parser = try SPParser(source, mode: mode,
                                  limits: LiquidLimits(nestingDepth: nestingDepth),
                                  workCeiling: ceiling)
        do {
            let result = try parser.parse()
            try verifyShape(result.template.ast, source: source)
            let total = result.work.reduce(0, +)
            if let ceiling {
                try require(total == ceiling, "exact work ceiling did not stop at the admitted total")
            }
            try json(["outcome": "accepted", "mode": mode.rawValue,
                      "capacity": nestingDepth, "work": result.work, "total": total])
        } catch LiquidError.limitExceeded("parseWork") {
            guard let ceiling else { throw ProbeFailure(description: "unexpected parseWork exhaustion") }
            let work = parser.observedWork
            try require(work.reduce(0, +) == ceiling, "below-ceiling work total mismatch")
            try json(["outcome": "parseWork", "mode": mode.rawValue,
                      "capacity": nestingDepth, "work": work, "total": work.reduce(0, +),
                      "publishedAST": false])
        }
    }

    private static func verifyShape(_ ast: ASTNode, source: String) throws {
        guard case .template(let nodes) = ast, nodes.count == 1,
              case .output(let expression, _) = nodes[0] else {
            throw ProbeFailure(description: "witness did not produce one output expression")
        }
        let expectedAccesses = source.utf8.filter { $0 == 91 }.count
        var pending: [LiquidExpression] = [expression]
        var accesses = 0
        var variables = 0
        var stringKeys = 0
        while let current = pending.popLast() {
            switch current {
            case .access(let base, let key, let command):
                try require(!command, "bracket lookup changed command semantics")
                accesses += 1
                pending.append(base)
                pending.append(key)
            case .variable(let name):
                try require(name.string == "a", "unexpected lookup variable")
                variables += 1
            case .literal(.string(let value)):
                try require(value.string == "k", "unexpected string key")
                stringKeys += 1
            default:
                throw ProbeFailure(description: "unexpected expression node in retained witness")
            }
        }
        try require(accesses == expectedAccesses, "access AST count mismatch")
        try require(variables == expectedAccesses, "base variable AST count mismatch")
        try require(stringKeys == 1, "string key AST missing")
    }

    private static func cancel(_ source: String, mode: LiquidSyntaxMode,
                               nestingDepth: Int, work: Int) async throws {
        let gate = Gate()
        let task = Task.detached {
            var parser = try SPParser(source, mode: mode,
                                      limits: LiquidLimits(nestingDepth: nestingDepth),
                                      checkpoint: { phase, observed in
                if phase == .expression && observed == work {
                    gate.reached.signal()
                    gate.resume.wait()
                }
            })
            return try parser.parse().work
        }
        let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async {
                continuation.resume(returning: gate.reached.wait(timeout: .now() + 10) == .success)
            }
        }
        guard reached else {
            gate.resume.signal()
            _ = try? await task.value
            throw ProbeFailure(description: "requested cancellation checkpoint was not reached")
        }
        task.cancel()
        gate.resume.signal()
        do {
            let work = try await task.value
            throw ProbeFailure(description: "cancelled parse published AST with work \(work)")
        } catch is CancellationError {
            try json(["outcome": "CancellationError", "mode": mode.rawValue,
                      "capacity": nestingDepth, "checkpoint": work, "publishedAST": false])
        }
    }
}
