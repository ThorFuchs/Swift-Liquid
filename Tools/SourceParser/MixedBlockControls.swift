// SPDX-License-Identifier: Apache-2.0
// Focused SP03.2B development controls. Not linked by the production package.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct MixedBlockFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw MixedBlockFailure(description: why) }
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
        throw MixedBlockFailure(description: "Invalid source published an AST")
    } catch LiquidError.syntax(let message, let line, let column) {
        if requireUnlocated {
            try require(line == nil && column == nil, "Orphan liquid delimiter invented coordinates")
        }
        return message
    }
}
private final class BlockTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    func hit(_ name: String) { lock.lock(); defer { lock.unlock() }; calls.append(name) }
    func take() -> [String] { lock.lock(); defer { lock.unlock() }; let value = calls; calls.removeAll(); return value }
}

@main struct MixedBlockControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let vectors: [(String, String, String)] = [
            ("capture", "{% capture c %}hello{% endcapture %}{{ c }}", "hello"),
            ("capture-empty", "{% assign c = 'old' %}{% capture c %}{% endcapture %}{{ c }}Z", "Z"),
            ("capture-unicode", "{% capture café %}é{% endcapture %}{{ café }}", "é"),
            ("capture-trim", "A  {%- capture c -%}  X  {%- endcapture -%}  {{ c }}", "AX"),
            ("nested-capture", "{% capture a %}A{% capture b %}B{% endcapture %}{{ b }}{% endcapture %}{{ a }}", "AB"),
            ("if-in-capture", "{% capture c %}{% if false %}A{% elsif true %}B{% else %}C{% endif %}{% endcapture %}{{ c }}", "B"),
            ("capture-in-if", "{% if false %}{% capture c %}A{% endcapture %}{% else %}{% capture c %}B{% endcapture %}{% endif %}{{ c }}", "B"),
            ("capture-in-unless", "{% unless false %}{% capture c %}U{% endcapture %}{% endunless %}{{ c }}", "U"),
            ("ifchanged-equal", "{% ifchanged %}A{% endifchanged %}{% ifchanged %}A{% endifchanged %}", "A"),
            ("ifchanged-distinct", "{% ifchanged %}A{% endifchanged %}{% ifchanged %}B{% endifchanged %}{% ifchanged %}A{% endifchanged %}", "ABA"),
            ("ifchanged-in-capture", "{% capture c %}{% ifchanged %}A{% endifchanged %}{% ifchanged %}A{% endifchanged %}{% endcapture %}{{ c }}", "A"),
            ("capture-in-ifchanged", "{% ifchanged %}{% capture c %}A{% endcapture %}{{ c }}{% endifchanged %}{% ifchanged %}A{% endifchanged %}", "A"),
            ("if-in-ifchanged", "{% ifchanged %}{% if true %}X{% endif %}{% endifchanged %}{% ifchanged %}X{% endifchanged %}", "X"),
            ("leafs-in-capture", "{% capture c %}{% increment n %}{% cycle 'A','B' %}{% decrement n %}{% endcapture %}{{ c }}", "0A0"),
            ("opaque-false-closes", "{% capture c %}{% raw %}{% endifchanged %}{% endraw %}{% comment %}{% endcapture %}{% endcomment %}{% endcapture %}{{ c }}", "{% endifchanged %}"),
            ("multiline-capture", "{% liquid\ncapture c\necho 'A'\nendcapture\necho c\n%}", "A"),
            ("multiline-ifchanged", "{% liquid\nifchanged\necho 'A'\nendifchanged\nifchanged\necho 'A'\nendifchanged\n%}", "A"),
            ("liquid-in-capture", "{% capture c %}{% liquid\nif true\necho 'X'\nendif\n%}{% endcapture %}{{ c }}", "X")
        ]
        let permissive: [(String, String, String)] = [
            ("quoted-name", "{% capture 'var' %}test{% endcapture %}{{ var }}", "test"),
            ("quoted-name-run", "{% capture '!!var??' %}X{% endcapture %}{{ var }}", "X"),
            ("integer-name", "{% capture 42 %}X{% endcapture %}Z", "Z"),
            ("fractional-name", "{% capture -3.9 %}X{% endcapture %}Z", "Z")
        ]
        let invalid: [(String, String)] = [
            ("capture-missing", "{% capture %}X{% endcapture %}"),
            ("capture-trailing", "{% capture c x %}X{% endcapture %}"),
            ("capture-invalid-quoted", "{% capture '!!!' %}X{% endcapture %}"),
            ("capture-unclosed", "{% capture c %}X"),
            ("ifchanged-unclosed", "{% ifchanged %}X"),
            ("ifchanged-header", "{% ifchanged x %}X{% endifchanged %}"),
            ("capture-close-suffix", "{% capture c %}X{% endcapture x %}"),
            ("ifchanged-close-suffix", "{% ifchanged %}X{% endifchanged x %}"),
            ("simple-branch", "{% ifchanged %}X{% else %}Y{% endifchanged %}"),
            ("wrong-close", "{% capture c %}X{% endif %}"),
            ("mixed-cross-close", "{% capture c %}{% if true %}X{% endcapture %}{% endif %}"),
            ("orphan-capture-close", "{% endcapture %}"),
            ("orphan-ifchanged-close", "{% endifchanged %}")
        ]
        let strict2Invalid: [(String, String)] = [
            ("strict2-quoted-target", "{% capture 'var' %}X{% endcapture %}"),
            ("strict2-numeric-target", "{% capture 42 %}X{% endcapture %}"),
            ("strict2-comma", "{% capture x , %}{% endcapture %}"),
            ("strict2-open-round", "{% capture x ( %}{% endcapture %}")
        ]
        let typedStrict2: Set<String> = ["capture-missing", "capture-trailing", "capture-invalid-quoted",
            "ifchanged-header", "capture-close-suffix", "ifchanged-close-suffix",
            "strict2-quoted-target", "strict2-numeric-target", "strict2-comma", "strict2-open-round"]
        let ownerRejections: [(String, String, String)] = [
            // Former prototype expectation: "Unexpected closing directive".
            // The product retains the specific historical orphan-liquid diagnostic,
            // without granting the statement authority to close the outer block.
            ("close-outer-from-liquid", "{% capture c %}{% liquid\nendcapture\n%}{% endcapture %}", "'endcapture' is not a valid delimiter for liquid tags. use %}"),
            ("close-inner-from-root", "{% liquid\ncapture c\necho 'x'\n%}{% endcapture %}", "'capture' tag was never closed"),
            ("ifchanged-escape-liquid", "{% liquid\nifchanged\necho 'x'\n%}{% endifchanged %}", "'ifchanged' tag was never closed"),
            ("branch-across-simple-frame", "{% if true %}{% capture c %}X{% else %}Y{% endcapture %}{% endif %}", "Unexpected branch directive")
        ]
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, _ error: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            rows.append(row)
        }
        for mode in modes {
            for (id, source, expected) in vectors + (mode == .strict2 ? [] : permissive) {
                do {
                    let old = try historicalTemplate(source, syntaxMode: mode)
                    let new = try native(source, mode: mode)
                    let previous = try await engine.renderWithDiagnostics(old)
                    let observed = try await engine.renderWithDiagnostics(new.template)
                    let direct = try await engine.render(new.template)
                    try require(previous.output.utf8.elementsEqual(expected.utf8), "Frozen oracle differs from authored expectation: \(previous.output.debugDescription)")
                    try require(observed.output.utf8.elementsEqual(expected.utf8) && direct.utf8.elementsEqual(expected.utf8), "Render differs: \(observed.output.debugDescription)")
                    try require(previous.diagnostics.isEmpty && observed.diagnostics.isEmpty && new.recoveries.isEmpty, "Unexpected diagnostics/recovery")
                    try require(try engine.inspect(old) == engine.inspect(new.template), "Inspection differs")
                    try require(try await engine.render(new.template) == direct, "State escaped render invocation")
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            for (id, source) in invalid + (mode == .strict2 ? strict2Invalid : []) {
                do {
                    let previous = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                    let observed = try rejected { _ = try native(source, mode: mode) }
                    if mode == .strict2 && typedStrict2.contains(id) {
                        try require(previous == observed, "Typed reason differs: \(previous) -> \(observed)")
                    }
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            // Source ownership is an explicit new-architecture contract. These
            // controls do not generally assert identical legacy diagnostics; the
            // two-route diagnostic comparison below is the explicit orphan exception.
            for (id, source, expected) in ownerRejections {
                do {
                    let orphanLiquidDelimiter = id == "close-outer-from-liquid"
                    let observed = try rejected(requireUnlocated: orphanLiquidDelimiter) { _ = try native(source, mode: mode) }
                    try require(observed == expected, "Wrong owner rejection: \(observed)")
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
                let source = "{% capture c %}{% if true %}X{% endif ignored %}{% endcapture %}{{ c }}"
                let result = try native(source, mode: mode)
                try require(try await engine.render(result.template) == "X", "Reviewed conditional suffix policy changed")
                report("conditional-suffix-retained", mode, "passed")
            } catch { report("conditional-suffix-retained", mode, "failed", String(describing: error)) }

            do {
                let trace = BlockTrace()
                let hidden = LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return "H" }])
                let live = LiquidHostObject("live", properties: [LiquidHostProperty("v") { trace.hit("live"); return "L" }])
                let source = "{% if false %}A{% else %}B{% else %}{% capture c %}{{ hidden.v }}{% endcapture %}{% ifchanged %}{{ hidden.v }}{% endifchanged %}{% endif %}{{ live.v }}"
                let old = try historicalTemplate(source, syntaxMode: mode)
                let result = try native(source, mode: mode)
                try require(trace.take().isEmpty, "Parsing called a host")
                let inspection = try engine.inspect(result.template)
                try require(trace.take().isEmpty && !inspection.variableRoots.contains("hidden") && inspection.variableRoots.contains("live"), "Discarded AST or inspection authority")
                let a = try await engine.render(old, hostObjects: [hidden, live])
                let oldCalls = trace.take()
                let b = try await engine.render(result.template, hostObjects: [hidden, live])
                try require(a == "BL" && b == a && oldCalls == ["live"] && trace.take() == oldCalls, "Discarded simple blocks executed")
                report("discarded-branch-host-authority", mode, "passed")
            } catch { report("discarded-branch-host-authority", mode, "failed", String(describing: error)) }

            do {
                let source = "before\n{% capture c %}{% if 5 > 'x' %}{% assign y = 1 %}{% endif %}{% endcapture %}after"
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let a = try await engine.renderWithDiagnostics(old)
                let b = try await engine.renderWithDiagnostics(new.template)
                try require(a.output.utf8.elementsEqual(b.output.utf8) && a.diagnostics == b.diagnostics && a.diagnostics.count == 1, "Nested recovery differs")
                report("nested-conditional-diagnostic", mode, "passed")
            } catch { report("nested-conditional-diagnostic", mode, "failed", String(describing: error)) }
        }

        for (source, expected) in [
            ("{% capture '!!var??' %}X{% endcapture %}", "var"),
            ("{% capture 42 %}X{% endcapture %}", "42"),
            ("{% capture -3.9 %}X{% endcapture %}", "-3")
        ] {
            for mode in [LiquidSyntaxMode.lax, .strict] {
                do {
                    let old = try historicalTemplate(source, syntaxMode: mode)
                    let new = try native(source, mode: mode)
                    guard case .template(let before) = old.ast, case .template(let after) = new.template.ast,
                          before.count == 1, after.count == 1,
                          case .capture(let a, _) = before[0], case .capture(let b, _) = after[0] else {
                        throw MixedBlockFailure(description: "Capture AST shape")
                    }
                    try require(a == b && b.string.utf8.elementsEqual(expected.utf8), "Capture name bytes changed")
                    report("capture-target-\(expected)", mode, "passed")
                } catch { report("capture-target-\(expected)", mode, "failed", String(describing: error)) }
            }
        }

        for depth in [14, 15, 16] {
            do {
                let source = String(repeating: "{% capture c %}", count: depth) + "X" + String(repeating: "{% endcapture %}", count: depth)
                let limits = LiquidLimits(nestingDepth: 16)
                if depth == 14 {
                    let result = try native(source, mode: .strict2, limits: limits)
                    try validateTemplate(result.template.ast, limits: limits)
                } else {
                    do {
                        _ = try native(source, mode: .strict2, limits: limits)
                        throw MixedBlockFailure(description: "Excess depth published AST")
                    } catch LiquidError.limitExceeded("nestingDepth") { }
                }
                report("capture-depth-\(depth)", .strict2, "passed")
            } catch { report("capture-depth-\(depth)", .strict2, "failed", String(describing: error)) }
        }
        do {
            let source = "{% capture " + String(repeating: "a", count: 1024) + " %}{% ifchanged %}X{% endifchanged %}{% endcapture %}"
            let first = try native(source, mode: .strict2)
            let total = first.work.reduce(0, +)
            let exact = try native(source, mode: .strict2, ceiling: total)
            try require(exact.work == first.work, "Work accounting at exact ceiling")
            do { _ = try native(source, mode: .strict2, ceiling: total - 1); throw MixedBlockFailure(description: "Exhaustion published AST") }
            catch LiquidError.limitExceeded("parseWork") { }
            let cancelled = Task { () -> Bool in
                do {
                    _ = try native(source, mode: .strict2, checkpoint: { phase, work in
                        if phase == .expression && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await cancelled.value, "Cancellation during capture header did not remain terminal")
            report("mixed-block-work-cancellation", .strict2, "passed")
        } catch { report("mixed-block-work-cancellation", .strict2, "failed", String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.2B focused development only", "rows": rows, "total": rows.count,
            "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
