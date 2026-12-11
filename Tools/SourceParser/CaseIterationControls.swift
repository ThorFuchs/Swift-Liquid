// SPDX-License-Identifier: Apache-2.0
// Focused SP03.3 development controls; not linked by the production package.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct CaseIterationFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw CaseIterationFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, limits: LiquidLimits = .default,
                    ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}
private func rejected(requireUnlocated: Bool = false, _ operation: () throws -> Void) throws -> String {
    do {
        try operation()
        throw CaseIterationFailure(description: "Invalid source published an AST")
    } catch LiquidError.syntax(let message, let line, let column) {
        if requireUnlocated {
            try require(line == nil && column == nil, "Orphan liquid delimiter invented coordinates")
        }
        return message
    }
}
private final class CaseIterationTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    func hit(_ name: String) { lock.lock(); defer { lock.unlock() }; calls.append(name) }
    func take() -> [String] { lock.lock(); defer { lock.unlock() }; let value = calls; calls.removeAll(); return value }
}

@main struct CaseIterationControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let context: LiquidObject = ["x": 0, "items": ["a", "b", "c", "d"], "emptyItems": [],
                                     "bounds": ["count": 2], "offsets": [1], "foo": ["bar": "baz"],
                                     "sizes": ["n": 2], "bad": "bad"]
        let table = "<tr class=\"row1\">\n<td class=\"col1\">1</td><td class=\"col2\">2</td><td class=\"col3\">3</td></tr>\n"
        let tableEmpty = "<tr class=\"row1\">\n</tr>\n"
        let tableTwo = "<tr class=\"row1\">\n<td class=\"col1\">2</td><td class=\"col2\">3</td></tr>\n<tr class=\"row2\"><td class=\"col1\">4</td><td class=\"col2\">5</td></tr>\n"
        let vectors: [(String, String, String)] = [
            ("case-basic", "{% case 1 %}{% when 1 %}A{% else %}B{% endcase %}", "A"),
            ("case-unmatched", "{% case 2 %}{% when 1 %}A{% else %}B{% endcase %}", "B"),
            ("case-prefix", "{% case 1 %}ignored{{ hidden }}{% when 1 %}A{% endcase %}", "A"),
            ("case-reevaluation", "{% case x %}{% when 0 %}A{% assign x = 1 %}{% when 1 %}B{% assign x = 2 %}{% when 2 %}C{% else %}E{% endcase %}", "ABC"),
            ("case-comma", "{% case x %}{% when 0, 1 %}A{% assign x = 1 %}{% else %}E{% endcase %}", "AA"),
            ("case-or", "{% case x %}{% when 0 or 1 %}A{% assign x = 1 %}{% else %}E{% endcase %}", "AA"),
            ("case-else-order", "{% case x %}{% else %}E{% assign x = 1 %}{% when 1 %}B{% else %}Z{% endcase %}", "EB"),
            ("case-no-when", "{% case (1..3) %}{% endcase %}", ""),
            ("case-only-else", "{% case (1..3) %}{% else %}E{% endcase %}", "E"),
            ("case-capture-mutation", "{% case x %}{% when 0 %}A{% capture x %}one{% endcapture %}{% when 'one' %}B{% endcase %}", "AB"),
            ("case-conditional", "{% case 1 %}{% when 1 %}{% if true %}X{% endif %}{% endcase %}", "X"),
            ("for-range", "{% for i in (1..3) %}{{ i }}{% endfor %}", "123"),
            ("for-reversed", "{% for i in (1..3) reversed %}{{ i }}{% endfor %}", "321"),
            ("for-literal-limit", "{% for i in items limit:2 %}{{ i }}{% endfor %}", "ab"),
            ("for-quoted-limit", "{% for i in items limit:'2' %}{{ i }}{% endfor %}", "ab"),
            ("for-fractional-limit", "{% for i in items limit:2.9 %}{{ i }}{% endfor %}", "ab"),
            ("for-dynamic-bounds", "{% for i in items limit: bounds.count offset: offsets[0] %}{{ i }}{% endfor %}", "bc"),
            ("for-empty", "{% for i in emptyItems %}X{% else %}E{% endfor %}", "E"),
            ("for-nonempty", "{% for i in (1..2) %}{{ i }}{% else %}E{% endfor %}", "12"),
            ("for-continue", "{% for i in (1..3) %}{% if i == 2 %}{% continue %}{% endif %}{{ i }}{% endfor %}", "13"),
            ("for-break", "{% for i in (1..3) %}{% if i == 2 %}{% break %}{% endif %}{{ i }}{% endfor %}", "1"),
            ("for-nested", "{% for i in (1..2) %}{% for j in (1..2) %}{{ i }}{{ j }}{% endfor %}{% endfor %}", "11122122"),
            ("for-case", "{% for i in (1..2) %}{% case i %}{% when 1 %}A{% else %}B{% endcase %}{% endfor %}", "AB"),
            ("for-capture", "{% for i in (1..3) %}{% capture c %}{{ i }}{% endcapture %}{% endfor %}{{ c }}", "3"),
            ("for-cycle", "{% for i in (1..3) %}{% cycle 'A','B' %}{% endfor %}", "ABA"),
            ("for-multiline", "{% liquid\nfor i in (1..3)\necho i\nendfor\n%}", "123"),
            ("case-multiline", "{% liquid\ncase 1\nwhen 1\necho 'A'\nelse\necho 'B'\nendcase\n%}", "A"),
            ("table-basic", "{% tablerow i in (1..3) %}{{ i }}{% endtablerow %}", table),
            ("table-separated-attributes", "{% tablerow i in (1..10) cols:2, limit:4, offset:1 %}{{ i }}{% endtablerow %}", tableTwo),
            ("table-empty", "{% tablerow i in emptyItems %}{{ i }}{% endtablerow %}", tableEmpty),
            ("table-nil-limit", "{% tablerow i in (1..3) limit:nil %}{{ i }}{% endtablerow %}", tableEmpty),
            ("table-ignored-range", "{% tablerow i in (1..3) range:(1..10) %}{{ i }}{% endtablerow %}", table),
            ("table-dynamic-limit", "{% tablerow i in (1..3) limit:bad %}{{ i }}{% endtablerow %}", tableEmpty),
            ("table-multiline", "{% liquid\ntablerow i in (1..3)\necho i\nendtablerow\n%}", table)
        ]
        let permissive: [(String, String, String)] = [
            ("case-suffix", "{% case 1 bar %}{% when 1 %}one{% else %}two{% endcase %}", "one"),
            ("when-suffix", "{% case 1 %}{% when 1 bar %}one{% else %}two{% endcase %}", "one"),
            ("case-arrow", "{% case foo=>bar %}{% when 'baz' %}one{% else %}two{% endcase %}", "one"),
            ("when-arrow", "{% case 'baz' %}{% when foo=>bar %}one{% else %}two{% endcase %}", "one"),
            ("case-single-equals", "{% case foo=bar %}{% when 'baz' %}one{% else %}two{% endcase %}", "one"),
            ("case-spaced-arrow", "{% case foo => bar %}{% when 'baz' %}one{% else %}two{% endcase %}", "two"),
            ("when-and-inert", "{% case 1 %}{% when 1 and 2 %}bad{% else %}E{% endcase %}", "E"),
            ("case-filter", "{% case 'x' | upcase %}{% when 'X' %}A{% endcase %}", "A"),
            ("when-filter", "{% case 'X' %}{% when 'x' | upcase %}A{% endcase %}", "A"),
            ("for-filtered-collection", "{% for i in items | reverse limit:2 %}{{ i }}{% endfor %}", "dc"),
            ("table-unknown-attribute", "{% tablerow i in (1..3) unknown:10 %}{{ i }}{% endtablerow %}", table),
            ("table-incomplete-attribute", "{% tablerow i in (1..3) limit:foo=>bar %}{{ i }}{% endtablerow %}", tableEmpty)
        ]
        let duplicates = [
            ("offset:continue offset:3", "a|d"),
            ("offset:3 offset:continue", "a|bcd"),
            ("offset: bounds.count offset:1", "a|bcd"),
            ("offset:1 offset: bounds.count", "a|cd"),
            ("limit: bounds.count limit:1", "a|a"),
            ("limit:1 limit: bounds.count", "a|ab"),
            ("offset:continue", "a|bcd")
        ]
        let invalid: [(String, String)] = [
            ("case-missing", "{% case %}{% endcase %}"),
            ("when-missing", "{% case 1 %}{% when %}{% endcase %}"),
            ("when-trailing-comma", "{% case 1 %}{% when 1, %}A{% endcase %}"),
            ("case-else-argument", "{% case 1 %}{% else extra %}A{% endcase %}"),
            ("for-missing-variable", "{% for %}{% endfor %}"),
            ("for-missing-in", "{% for i of items %}{% endfor %}"),
            ("for-missing-collection", "{% for i in %}{% endfor %}"),
            ("for-unknown-attribute", "{% for i in items extra %}{% endfor %}"),
            ("for-bool-limit", "{% for i in items limit:true %}{% endfor %}"),
            ("for-missing-colon", "{% for i in items limit 2 %}{% endfor %}"),
            ("for-duplicate-else", "{% for i in items %}A{% else %}B{% else %}C{% endfor %}"),
            ("table-missing-in", "{% tablerow i of items %}{% endtablerow %}"),
            ("table-else", "{% tablerow i in items %}A{% else %}B{% endtablerow %}")
        ]
        let strict2Invalid: [(String, String, String)] = [
            ("strict2-for-pipe", "{% for i in items | %}{% endfor %}", "Expected end_of_string but found pipe"),
            ("strict2-table-pipe", "{% tablerow i in items | %}{% endtablerow %}", "Expected end_of_string but found pipe"),
            ("strict2-case-pipe", "{% case x | %}{% endcase %}", "Expected end_of_string but found pipe"),
            ("strict2-when-pipe", "{% case x %}{% when x | %}{% endcase %}", "Expected end_of_string but found pipe"),
            ("strict2-for-attribute", "{% for i in items step , %}{% endfor %}", "Invalid attribute in for loop. Valid attributes are limit and offset"),
            ("strict2-table-attribute", "{% tablerow i in items step , %}{% endtablerow %}", "Invalid attribute 'step' in tablerow loop. Valid attributes are cols, limit, offset, and range"),
            ("strict2-late-reversed", "{% for i in items limit:2 reversed %}{% endfor %}", "Invalid attribute in for loop. Valid attributes are limit and offset"),
            ("strict2-for-trailing-comma", "{% for i in items limit:2, %}{% endfor %}", "Invalid attribute in for loop. Valid attributes are limit and offset"),
            ("strict2-when-and", "{% case 1 %}{% when 1 and 2 %}{% endcase %}", "Invalid value for parameter 'when' (expected comma or or)")
        ]
        let ownerRejections: [(String, String, String)] = [
            ("when-cross-for", "{% case 1 %}{% when 1 %}{% for i in items %}{% when 2 %}{% endfor %}{% endcase %}", "Unexpected branch directive"),
            ("endfor-cross-case", "{% for i in items %}{% case i %}{% when 1 %}{% endfor %}{% endcase %}", "Mismatched closing directive"),
            ("endtable-cross-capture", "{% tablerow i in items %}{% capture c %}{% endtablerow %}{% endcapture %}", "Mismatched closing directive"),
            // Former prototype expectation: "Unexpected closing directive".
            // The product retains the specific historical orphan-liquid diagnostic,
            // without granting the statement authority to close the outer block.
            ("case-outer-liquid", "{% case 1 %}{% when 1 %}{% liquid\nendcase\n%}{% endcase %}", "'endcase' is not a valid delimiter for liquid tags. use %}"),
            ("for-inner-liquid", "{% liquid\nfor i in items\necho i\n%}{% endfor %}", "'for' tag was never closed"),
            ("prefix-nested-when", "{% case 1 %}{% if true %}{% when 1 %}{% endif %}{% endcase %}", "Unexpected branch directive")
        ]

        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, _ error: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            rows.append(row)
        }
        for mode in modes {
            let duplicateVectors = duplicates.enumerated().map { index, item in
                ("for-duplicate-\(index)", "{% for i in items limit:1 %}{{ i }}{% endfor %}|{% for i in items \(item.0) %}{{ i }}{% endfor %}", item.1)
            }
            for (id, source, expected) in vectors + duplicateVectors + (mode == .strict2 ? [] : permissive) {
                // The retained TableRowCompatibilityTests fixture has no bound foo.
                // The shared dictionary foo belongs to the case/when arrow controls.
                let caseContext: LiquidObject = id == "table-incomplete-attribute" ? [:] : context
                do {
                    let old = try historicalTemplate(source, syntaxMode: mode)
                    let new = try native(source, mode: mode)
                    let before = try await engine.renderWithDiagnostics(old, context: caseContext)
                    let after = try await engine.renderWithDiagnostics(new.template, context: caseContext)
                    let direct = try await engine.render(new.template, context: caseContext)
                    try require(before.output.utf8.elementsEqual(expected.utf8), "Frozen oracle differs: \(before.output.debugDescription)")
                    try require(after.output.utf8.elementsEqual(expected.utf8) && direct.utf8.elementsEqual(expected.utf8), "Candidate differs: \(after.output.debugDescription)")
                    try require(before.diagnostics.isEmpty && after.diagnostics.isEmpty && new.recoveries.isEmpty, "Unexpected diagnostics")
                    try require(try engine.inspect(old) == engine.inspect(new.template), "Inspection differs")
                    let oldMetrics = try await engine.renderWithMetrics(old, context: caseContext)
                    let newMetrics = try await engine.renderWithMetrics(new.template, context: caseContext)
                    try require(oldMetrics.metrics.renderSteps == newMetrics.metrics.renderSteps &&
                                oldMetrics.output.utf8.elementsEqual(newMetrics.output.utf8), "Render work or output differs")
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }

            // Preserve the original SP03.3 failing input, including its bound
            // dictionary root. A compatible parser must not reinterpret the
            // case/when-specific arrow lookup or suppress the integer failure.
            if mode != .strict2 {
                let id = "table-incomplete-attribute-bound-root"
                var stage = "legacy parse"
                do {
                    let source = "{% tablerow i in (1..3) limit:foo=>bar %}{{ i }}{% endtablerow %}"
                    let old = try historicalTemplate(source, syntaxMode: mode)
                    stage = "native parse"
                    let new = try native(source, mode: mode)
                    stage = "AST and inspection"
                    for (route, template) in [("legacy", old), ("native", new.template)] {
                        guard case .template(let nodes) = template.ast, nodes.count == 1,
                              case .tablerow(_, _, _, let params) = nodes[0],
                              params.limit == .variable(InlineString("foo")) else {
                            throw CaseIterationFailure(description: "\(route) table attribute did not retain the leading root")
                        }
                    }
                    try require(new.recoveries.isEmpty && (try engine.inspect(old) == engine.inspect(new.template)),
                                "Parser recovery or inspection differs")
                    stage = "legacy diagnostic render"
                    let before = try await engine.renderWithDiagnostics(old, context: context)
                    stage = "native diagnostic render"
                    let after = try await engine.renderWithDiagnostics(new.template, context: context)
                    try require(before.diagnostics.map(\.message) == ["invalid integer"] &&
                                after.diagnostics == before.diagnostics &&
                                before.output.utf8.elementsEqual(after.output.utf8),
                                "Bound dictionary recovery differs")
                    for (route, template) in [("legacy", old), ("native", new.template)] {
                        stage = "\(route) throwing render"
                        do {
                            _ = try await engine.render(template, context: context)
                            throw CaseIterationFailure(description: "Bound dictionary unexpectedly rendered")
                        } catch LiquidError.rendering("invalid integer") { }
                    }
                    report(id, mode, "passed")
                } catch {
                    report(id, mode, "failed", "\(stage): \(error)")
                }
            }

            for (id, source) in invalid {
                do {
                    let before = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                    let after = try rejected { _ = try native(source, mode: mode) }
                    if id == "for-missing-in" || id == "for-unknown-attribute" || id == "table-missing-in" {
                        try require(before == after, "Header reason differs: \(before) -> \(after)")
                    }
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            if mode == .strict2 {
                for (id, source, expected) in strict2Invalid {
                    do {
                        let before = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                        let after = try rejected { _ = try native(source, mode: mode) }
                        try require(before == expected && after == expected, "Typed reason differs: \(before) -> \(after)")
                        report(id, mode, "passed")
                    } catch { report(id, mode, "failed", String(describing: error)) }
                }
            }
            for (id, source, expected) in ownerRejections {
                do {
                    let orphanLiquidDelimiter = id == "case-outer-liquid"
                    let after = try rejected(requireUnlocated: orphanLiquidDelimiter) { _ = try native(source, mode: mode) }
                    try require(after == expected, "Wrong owner rejection: \(after)")
                    if orphanLiquidDelimiter {
                        // Each route must independently throw typed syntax, with
                        // the exact reason and no fabricated original coordinates.
                        let historical = try rejected(requireUnlocated: true) {
                            _ = try historicalTemplate(source, syntaxMode: mode)
                        }
                        let product = try rejected(requireUnlocated: true) {
                            _ = try LiquidTemplate(source, syntaxMode: mode)
                        }
                        try require(historical == expected && product == expected,
                                    "Historical or public orphan delimiter diagnostic differs")
                    }
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }

            do {
                let source = "{% case 1 %}{{ hidden.v }}{% when 1, 1 %}{{ live.v }}{% endcase %}"
                let trace = CaseIterationTrace()
                let hidden = LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return "H" }])
                let live = LiquidHostObject("live", properties: [LiquidHostProperty("v") { trace.hit("live"); return "L" }])
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let inspection = try engine.inspect(new.template)
                try require(trace.take().isEmpty && !inspection.variableRoots.contains("hidden") &&
                            inspection.variableRoots.contains("live"), "Prefix gained executable authority")
                let a = try await engine.render(old, hostObjects: [hidden, live])
                let oldCalls = trace.take()
                let b = try await engine.render(new.template, hostObjects: [hidden, live])
                try require(a == "LL" && b == a && oldCalls == ["live", "live"] && trace.take() == oldCalls,
                            "Branch reevaluation or host authority differs")
                report("case-prefix-and-host-reevaluation", mode, "passed")
            } catch { report("case-prefix-and-host-reevaluation", mode, "failed", String(describing: error)) }

            do {
                let source = "{% for i in (1..3) offset: bad %}{% endfor %}"
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let a = try await engine.renderWithDiagnostics(old, context: context)
                let b = try await engine.renderWithDiagnostics(new.template, context: context)
                try require(a.diagnostics.count == 1 && a.diagnostics == b.diagnostics &&
                            a.output.utf8.elementsEqual(b.output.utf8), "Loop recovery differs")
                report("loop-runtime-diagnostic", mode, "passed")
            } catch { report("loop-runtime-diagnostic", mode, "failed", String(describing: error)) }
        }

        do {
            let source = "{% for i in items limit: bounds.count limit:2 offset:1 offset:continue %}{{ i }}{% else %}E{% endfor %}"
            let result = try native(source, mode: .strict2)
            guard case .template(let nodes) = result.template.ast, nodes.count == 1,
                  case .for(let name, let collection, _, let empty, let params) = nodes[0] else {
                throw CaseIterationFailure(description: "For AST shape")
            }
            try require(name.equals("i") && collection == .variable(InlineString("items")) && empty?.count == 1 &&
                        params.limit == 2 && params.limitExpression == nil && params.offset == nil &&
                        params.offsetExpression == nil && params.offsetContinue && !params.reversed, "Duplicate attributes retained stale state")
            report("for-ast-last-occurrence", .strict2, "passed")
        } catch { report("for-ast-last-occurrence", .strict2, "failed", String(describing: error)) }

        for depth in [14, 15, 16] {
            do {
                let source = String(repeating: "{% for i in (1..1) %}", count: depth) + "X" + String(repeating: "{% endfor %}", count: depth)
                let limits = LiquidLimits(nestingDepth: 16)
                if depth == 14 {
                    let result = try native(source, mode: .strict2, limits: limits)
                    try validateTemplate(result.template.ast, limits: limits)
                } else {
                    do {
                        _ = try native(source, mode: .strict2, limits: limits)
                        throw CaseIterationFailure(description: "Excess depth published AST")
                    } catch LiquidError.limitExceeded("nestingDepth") { }
                }
                report("for-depth-\(depth)", .strict2, "passed")
            } catch { report("for-depth-\(depth)", .strict2, "failed", String(describing: error)) }
        }
        do {
            let values = Array(repeating: "1", count: 32).joined(separator: ",")
            let source = "{% case 1 %}{% when \(values) %}" + String(repeating: "{{ 'x' }}", count: 16) + "{% endcase %}"
            let first = try native(source, mode: .strict2)
            let total = first.work.reduce(0, +)
            let exact = try native(source, mode: .strict2, ceiling: total)
            try require(exact.work == first.work, "Work accounting at exact ceiling")
            try require(try await engine.render(first.template) == String(repeating: "x", count: 512), "Repeated branch projection")
            do { _ = try native(source, mode: .strict2, ceiling: total - 1); throw CaseIterationFailure(description: "Exhaustion published AST") }
            catch LiquidError.limitExceeded("parseWork") { }
            let cancelled = Task { () -> Bool in
                do {
                    _ = try native(source, mode: .strict2, checkpoint: { phase, work in
                        if phase == .validation && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await cancelled.value, "Cancellation during branch work did not remain terminal")
            report("case-fanout-work-cancellation", .strict2, "passed")
        } catch { report("case-fanout-work-cancellation", .strict2, "failed", String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.3 focused development only", "rows": rows, "total": rows.count,
            "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
