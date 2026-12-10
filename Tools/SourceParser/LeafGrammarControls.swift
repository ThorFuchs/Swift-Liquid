// SPDX-License-Identifier: Apache-2.0
// Focused SP03.2A development controls. Not part of the production SwiftPM targets.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct LeafCheckFailure: Error { let message: String }
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw LeafCheckFailure(message: why) }
}

private func native(_ text: String, mode: LiquidSyntaxMode, limits: LiquidLimits = .default,
                    ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}

private func syntax(_ operation: () throws -> Void) throws -> (String, Int?, Int?) {
    do {
        try operation()
        throw LeafCheckFailure(message: "Invalid source published an AST")
    } catch LiquidError.syntax(let message, let line, let column) {
        return (message, line, column)
    }
}

private struct RenderVector {
    let id: String
    let source: String
    let expected: String
}

@main struct LeafGrammarControls {
    static func main() async throws {
        let modes: [(String, LiquidSyntaxMode)] = [("lax", .lax), ("strict", .strict), ("strict2", .strict2)]
        let context: LiquidObject = ["n": "N", "x": "X", "05": "zero-five", "5": "five", "obj": ["key": "K"]]
        let engine = LiquidEngine()
        let all: [RenderVector] = [
            .init(id: "counter-order", source: "{% increment c %}|{% increment c %}|{% decrement c %}|{% decrement c %}", expected: "0|1|1|0"),
            .init(id: "counter-isolation", source: "{% assign c = 'assigned' %}{% increment c %}{{ c }}", expected: "0assigned"),
            .init(id: "counter-predicate", source: "{% increment count? %}{% increment count? %}{% decrement count? %}", expected: "011"),
            .init(id: "counter-dash", source: "{% increment some-thing %}{% decrement some-thing %}", expected: "00"),
            .init(id: "counter-unicode", source: "{% increment café %}{% decrement café %}", expected: "00"),
            .init(id: "root-break", source: "A{% break %}B", expected: "A"),
            .init(id: "root-continue", source: "A{% continue %}B", expected: "A"),
            .init(id: "owned-conditional-break", source: "A{% if true %}{% break %}{% endif %}B", expected: "A"),
            .init(id: "literal-cycle-grouping", source: "{% cycle 'a', 'b' %}{% cycle 'a', 'b' %}", expected: "ab"),
            .init(id: "named-cycle-grouping", source: "{% cycle 'g': 'a', 'b' %}{% cycle 'g': 'a', 'b' %}", expected: "ab"),
            .init(id: "variable-cycle-sites", source: "{% cycle x, 'b' %}{% cycle x, 'b' %}", expected: "XX"),
            .init(id: "lookup-operand", source: "{% cycle obj.key, 'b' %}", expected: "K"),
            .init(id: "bracket-operand", source: "{% cycle obj['key'], 'b' %}", expected: "K"),
            .init(id: "quoted-comma", source: "{% cycle 'a,b', 'c' %}", expected: "a,b"),
            .init(id: "terminal-comma", source: "{% cycle 'a', %}", expected: "a"),
            .init(id: "multiline-owned-statements", source: "{% liquid\nincrement c\ncycle 'x', 'y'\ndecrement c\n%}", expected: "0x0"),
            .init(id: "inert-comment", source: "{% comment %}{% increment c %}{% cycle 'bad' %}{% endcomment %}{% increment c %}", expected: "0"),
            .init(id: "inert-raw", source: "{% raw %}{% increment c %}{% endraw %}{% increment c %}", expected: "{% increment c %}0")
        ]
        let permissive: [RenderVector] = [
            .init(id: "empty-counter", source: "{% increment %}{% decrement %}", expected: "00"),
            .init(id: "cycle-fragment-identifier-colon", source: "{% assign n = 'N' %}{% cycle n e: 'a', 'b', 'c' %}", expected: "N"),
            .init(id: "cycle-fragment-identifier", source: "{% assign n = 'N' %}{% cycle n e 'a', 'b', 'c' %}", expected: "N"),
            .init(id: "cycle-fragment-quoted", source: "{% cycle 'a' 'b', 'c' %}", expected: "a"),
            .init(id: "cycle-group-fragment", source: "{% cycle name: 'a' 'b', 'c' %}", expected: "a"),
            .init(id: "cycle-later-fragment", source: "{% cycle name: 'a', 'b' 'c' %}", expected: "a"),
            .init(id: "cycle-dot-number", source: "{% cycle .5, .4 %}", expected: "five"),
            .init(id: "cycle-dot-number-group", source: "{% cycle .5: 'a', 'b' %}", expected: "a"),
            .init(id: "cycle-dot-number-spelling", source: "{% cycle .05 %}", expected: "zero-five"),
            .init(id: "discarded-quoted-comma", source: "{% cycle 'a' 'discard,me', 'b' %}{% cycle 'a' 'discard,me', 'b' %}", expected: "ab"),
            .init(id: "discarded-lookup", source: "{% cycle 'a' hidden.v, 'b' %}", expected: "a"),
            .init(id: "inline-counter-comment", source: "{% increment c # inert %}{% decrement c %}", expected: "00")
        ]
        var rows: [[String: Any]] = []
        func report(_ id: String, mode: String, outcome: String, error: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode, "status": outcome]
            if let error { row["error"] = error }
            rows.append(row)
        }
        for (modeName, mode) in modes {
            let vectors = all + (mode == .strict2 ? [] : permissive)
            for vector in vectors {
                do {
                    let old = try historicalTemplate(vector.source, syntaxMode: mode)
                    let new = try native(vector.source, mode: mode)
                    let previous = try await engine.renderWithDiagnostics(old, context: context)
                    let observed = try await engine.renderWithDiagnostics(new.template, context: context)
                    let direct = try await engine.render(new.template, context: context)
                    try require(previous.output.utf8.elementsEqual(vector.expected.utf8),
                                "Legacy oracle no longer matches authored expected bytes: \(previous.output.debugDescription)")
                    try require(observed.output.utf8.elementsEqual(previous.output.utf8) &&
                                direct.utf8.elementsEqual(previous.output.utf8), "Render bytes differ: \(observed.output.debugDescription)")
                    try require(previous.diagnostics.isEmpty && observed.diagnostics.isEmpty && new.recoveries.isEmpty, "Unexpected diagnostic/recovery")
                    try require(try engine.inspect(old) == engine.inspect(new.template), "Inspection differs")
                    report(vector.id, mode: modeName, outcome: "passed")
                } catch { report(vector.id, mode: modeName, outcome: "failed", error: String(describing: error)) }
            }

            let invalid = [
                "increment-number": "{% increment 42 %}", "decrement-number": "{% decrement 42 %}",
                "counter-reserved": "{% increment if %}", "counter-quoted": "{% decrement 'x' %}",
                "counter-trailing": "{% increment x 'hi' %}", "break-trailing": "{% break x %}",
                "continue-trailing": "{% continue , %}", "cycle-empty": "{% cycle %}",
                "cycle-empty-group": "{% cycle 'g': %}", "cycle-leading-comma": "{% cycle , 'x' %}",
                "cycle-double-comma": "{% cycle 'x',, 'y' %}", "cycle-lexical-error": "{% cycle 'x' !, 'y' %}",
                "cycle-forbidden-call": "{% cycle x() %}"
            ].sorted { $0.key < $1.key }
            var invalidCases = invalid
            if mode == .strict2 {
                invalidCases += [
                    ("strict2-empty-increment", "{% increment %}"), ("strict2-empty-decrement", "{% decrement %}"),
                    ("strict2-fragment", "{% cycle 'a' 'b', 'c' %}"),
                    ("strict2-dot-number", "{% cycle .5: 'a', 'b' %}"),
                    ("strict2-hash", "{% increment x # inert %}")
                ]
            }
            for (id, source) in invalidCases {
                do {
                    let previous = try syntax { _ = try historicalTemplate(source, syntaxMode: mode) }
                    let observed = try syntax { _ = try native(source, mode: mode) }
                    // Known pinned top-level typed diagnostic witnesses must
                    // retain their reasons. General diagnostic projection is
                    // a separate SP03.5 closure gate.
                    if mode == .strict2 && ["increment-number", "decrement-number", "counter-quoted", "counter-trailing",
                                            "break-trailing", "continue-trailing", "strict2-empty-increment", "strict2-empty-decrement",
                                            "strict2-fragment", "cycle-empty", "cycle-leading-comma", "cycle-double-comma", "cycle-empty-group"].contains(id) {
                        try require(previous.0 == observed.0, "Diagnostic changed: \(previous.0) -> \(observed.0)")
                    }
                    report(id, mode: modeName, outcome: "passed")
                } catch { report(id, mode: modeName, outcome: "failed", error: String(describing: error)) }
            }
        }

        do {
            let result = try native("{% cycle x, 'b' %}{% cycle x, 'b' %}", mode: .strict2)
            guard case .template(let nodes) = result.template.ast, nodes.count == 2,
                  case .cycle(let aGroup, let aItems, let aSite) = nodes[0],
                  case .cycle(let bGroup, let bItems, let bSite) = nodes[1] else {
                throw LeafCheckFailure(message: "Cycle AST shape")
            }
            try require(aGroup == nil && bGroup == nil && aItems == [.variable("x"), .literal(.string("b"))] &&
                        bItems == aItems && aSite !== bSite, "Cycle item order or immutable site identity")
            let first = try await engine.render(result.template, context: context)
            let second = try await engine.render(result.template, context: context)
            try require(first == "XX" && second == first, "Cycle state escaped render invocation")
            report("cycle-site-identity-and-reuse", mode: "strict2", outcome: "passed")
        } catch { report("cycle-site-identity-and-reuse", mode: "strict2", outcome: "failed", error: String(describing: error)) }

        do {
            let text = "A{% cycle 'a,b', x %}{{ tail }}"
            let admission = try SONativeSourceAdmission.admit(text, limit: LiquidLimits.default.sourceBytes)
            var budget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let tape = try SOFrameTape.nativeFraming(admission: admission, name: "root", limits: .default, budget: &budget)
            let source = tape.sourceBuffer
            let part = try tape.part(at: 1)
            let owner = try tape.ownedPayload(frame: part.frame, source: source)
            let payload = try owner.child((owner.range.lowerBound + 6)..<owner.range.upperBound, source: source)
            var reader = try SOExpressionReader(source: source, payload: payload, mode: .strict2, depthLimit: 64, budget: budget)
            let first = try reader.headerOperand()
            try require(first.expression == .literal(.string("a,b")) &&
                        source.value(first.consumed.range).string == "'a,b'", "First operand extent")
            try require(try reader.headerConsume(44), "Comma must remain owned and unread")
            let second = try reader.headerOperand()
            try require(second.expression == .variable("x") &&
                        source.value(second.consumed.range).string == "x ", "Second operand extent")
            try reader.requireHeaderEnd()
            try require(reader.headerOffset == payload.range.upperBound, "Cursor escaped payload")
            var otherBudget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let other = try SPSourceBuffer(text, name: "root", budget: &otherBudget)
            do {
                _ = try SOExpressionReader(source: other, payload: first.consumed, mode: .strict2, depthLimit: 64, budget: otherBudget)
                throw LeafCheckFailure(message: "Foreign source accepted owned operand")
            } catch SPFailure.invalidOwnership { }
            do {
                _ = try first.consumed.child(owner.range, source: source)
                throw LeafCheckFailure(message: "Operand enlarged beyond its authority")
            } catch SPFailure.invalidOwnership { }
            report("owned-header-cursor", mode: "strict2", outcome: "passed")
        } catch { report("owned-header-cursor", mode: "strict2", outcome: "failed", error: String(describing: error)) }

        do {
            let text = "{% cycle 'a' " + String(repeating: "junk ", count: 300) + ", 'b' %}"
            let first = try native(text, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(text, mode: .lax, ceiling: total)
            try require(exact.work == first.work, "Exact work ceiling changed charges")
            do { _ = try native(text, mode: .lax, ceiling: total - 1); throw LeafCheckFailure(message: "Insufficient work admitted") }
            catch LiquidError.limitExceeded("parseWork") { }
            let cancelled = Task { () -> Bool in
                do {
                    _ = try native(text, mode: .lax, checkpoint: { phase, work in
                        if phase == .expression && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await cancelled.value, "Cancellation during discarded owned suffix did not remain terminal")
            report("header-budget-and-cancellation", mode: "lax", outcome: "passed")
        } catch { report("header-budget-and-cancellation", mode: "lax", outcome: "failed", error: String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.2A focused development only", "rows": rows, "total": rows.count,
            "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
