// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B1 development controls; existing reference fixtures are read, not rewritten.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct AssignmentGrammarFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw AssignmentGrammarFailure(description: why) }
}
private struct AssignmentRow: Decodable {
    let name: String
    let original: Bool
    let source: String
    let mode: String
    let parsed: Bool
    let output: String?
}
private func native(_ text: String, mode: LiquidSyntaxMode, limits: LiquidLimits = .default,
                    ceiling: Int? = nil, checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}
private func rejected(_ operation: () throws -> Void) throws -> String {
    do {
        try operation()
        throw AssignmentGrammarFailure(description: "Rejected target published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return message
    }
}

@main struct AssignmentGrammarControls {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            throw AssignmentGrammarFailure(description: "Supply the committed AssignmentTargetCases.json path")
        }
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixtures = try JSONDecoder().decode([AssignmentRow].self, from: Data(contentsOf: file))
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        try require(fixtures.count == 141 && fixtures.filter(\.original).count == 60 &&
                    Set(fixtures.map { $0.name + "|" + $0.mode }).count == 141,
                    "Unexpected frozen assignment inventory")
        for mode in modes {
            let selected = fixtures.filter { $0.mode == mode.rawValue }
            try require(selected.count == 47 && selected.filter(\.original).count == 20,
                        "Unexpected per-mode inventory")
        }

        let engine = LiquidEngine()
        let context: LiquidObject = ["x": "V"]
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, _ error: String? = nil,
                    legacyReason: String? = nil, nativeReason: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            if let legacyReason { row["legacyReason"] = legacyReason }
            if let nativeReason { row["nativeReason"] = nativeReason }
            rows.append(row)
        }
        for row in fixtures {
            guard let mode = LiquidSyntaxMode(rawValue: row.mode) else {
                throw AssignmentGrammarFailure(description: "Unknown fixture mode")
            }
            var stage = "legacy parse"
            var beforeReason: String?
            var afterReason: String?
            do {
                if row.parsed {
                    guard let expected = row.output else {
                        throw AssignmentGrammarFailure(description: "Accepted fixture missing expected output")
                    }
                    let before = try historicalTemplate(row.source, syntaxMode: mode)
                    stage = "native parse"
                    let after = try native(row.source, mode: mode)
                    try require(after.template.source.utf8.elementsEqual(row.source.utf8) &&
                                after.template.syntaxMode == mode && after.recoveries.isEmpty, "Source or mode changed")
                    stage = "render and inspection"
                    let a = try await engine.renderWithDiagnostics(before, context: context)
                    let b = try await engine.renderWithDiagnostics(after.template, context: context)
                    let c = try await engine.render(after.template, context: context)
                    try require(a.output.utf8.elementsEqual(expected.utf8) &&
                                b.output.utf8.elementsEqual(expected.utf8) &&
                                c.utf8.elementsEqual(expected.utf8) &&
                                a.diagnostics.isEmpty && b.diagnostics.isEmpty, "Frozen rendering differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "Inspection differs")
                    // Compare the actual assignment target, not only invisible output.
                    guard case .template(let oldNodes) = before.ast,
                          case .template(let newNodes) = after.template.ast,
                          let firstOld = oldNodes.first, let firstNew = newNodes.first,
                          case .assign(let oldName, let oldValue, _) = firstOld,
                          case .assign(let newName, let newValue, _) = firstNew else {
                        throw AssignmentGrammarFailure(description: "Assignment AST shape")
                    }
                    try require(oldName == newName && oldValue == newValue, "Assignment target or RHS AST differs")
                } else {
                    beforeReason = try rejected { _ = try historicalTemplate(row.source, syntaxMode: mode) }
                    stage = "native rejection"
                    afterReason = try rejected { _ = try native(row.source, mode: mode) }
                    if row.original {
                        try require(beforeReason?.contains("Syntax Error in 'assign'") == true &&
                                    afterReason == beforeReason, "Original assignment rejection reason differs")
                    }
                    // Supplementary target rows require syntax rejection, not
                    // complete diagnostic parity. Retain both actual reasons.
                }
                report(row.name, mode, "passed", legacyReason: beforeReason, nativeReason: afterReason)
            } catch {
                report(row.name, mode, "failed", "\(stage): \(error)", legacyReason: beforeReason, nativeReason: afterReason)
            }
        }

        let boundaries: [(String, String, String)] = [
            ("opaque-raw", "{% raw %}{% assign & = x %}{% endraw %}", "{% assign & = x %}"),
            ("opaque-comment", "{% comment %}{% assign & = x %}{% endcomment %}", ""),
            ("trim-and-utf8", "α\n{%- assign @foo = 'V' -%}{{ foo }}", "αV"),
            ("multiline-ordinary", "{% liquid\nassign foo = 'V'\necho foo\n%}", "V")
        ]
        for mode in modes {
            for (id, source, expected) in boundaries {
                do {
                    let before = try historicalTemplate(source, syntaxMode: mode)
                    let after = try native(source, mode: mode)
                    let a = try await engine.render(before)
                    let b = try await engine.render(after.template)
                    try require(a.utf8.elementsEqual(expected.utf8) && b.utf8.elementsEqual(expected.utf8) &&
                                after.template.source.utf8.elementsEqual(source.utf8) && after.recoveries.isEmpty,
                                "Boundary source or output differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "Boundary inspection differs")
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
        }
        do {
            let source = "{% assign " + String(repeating: "a", count: 8192) + " = 'V' %}"
            let result = try native(source, mode: .strict2, limits: .init(sourceBytes: source.utf8.count))
            let total = result.work.reduce(0, +)
            let exact = try native(source, mode: .strict2, limits: .init(sourceBytes: source.utf8.count), ceiling: total)
            try require(exact.work == result.work && exact.template.source == source, "Exact work/source boundary differs")
            do {
                _ = try native(source, mode: .strict2, ceiling: total - 1)
                throw AssignmentGrammarFailure(description: "Insufficient work admitted AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            do {
                _ = try native(source, mode: .strict2, limits: .init(sourceBytes: source.utf8.count - 1))
                throw AssignmentGrammarFailure(description: "Insufficient source limit admitted AST")
            } catch LiquidError.limitExceeded("sourceBytes") { }
            report("assignment-work-and-source-boundary", .strict2, "passed")
        } catch { report("assignment-work-and-source-boundary", .strict2, "failed", String(describing: error)) }

        do {
            let source = "{% assign " + String(repeating: "a", count: 8192) + " = 'V' %}"
            let task = Task { () -> Bool in
                do {
                    _ = try native(source, mode: .strict2, checkpoint: { phase, work in
                        if phase == .expression && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await task.value, "Cancellation during assignment target scan was not terminal")
            let healthy = try native("{% assign foo = 'V' %}{{ foo }}", mode: .strict2)
            try require(try await engine.render(healthy.template) == "V", "Healthy reuse failed")
            report("assignment-cancellation-and-reuse", .strict2, "passed")
        } catch { report("assignment-cancellation-and-reuse", .strict2, "failed", String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        try require(rows.count == 155, "Control inventory changed")
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.5B1 assignment target admission only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
