// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B3A controls: empty filter slots, output close-round and leading dash.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct FilterGrammarFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw FilterGrammarFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: .default,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}
private func rejected(_ operation: () throws -> Void, experimental: Bool = false) throws -> String {
    do {
        try operation()
        throw FilterGrammarFailure(description: "Rejected input published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return "syntax: " + message
    } catch SPFailure.unsupported(let reason, _) where experimental {
        return "experimental unsupported: " + reason
    }
}
private struct Vector {
    let id: String
    let source: String
    let output: String
    let recovery: String?
    init(_ id: String, _ source: String, _ output: String, recovery: String? = nil) {
        self.id = id
        self.source = source
        self.output = output
        self.recovery = recovery
    }
}

@main struct FilterGrammarControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let context: LiquidObject = ["-": "dash", "unused": "MUST NOT BE READ"]
        let permissive: [Vector] = [
            .init("output-leading-empty-slot", "{{ 'hello' || upcase }}", "HELLO"),
            .init("output-terminal-empty-slot", "{{ 'hello' | }}", "hello"),
            .init("output-interior-empty-slot", "{{ 'hello' | upcase || downcase }}", "hello"),
            .init("output-only-empty-slots", "{{ 'hello' || }}", "hello"),
            .init("output-filter-terminal-pipe", "{{ 'hello' | upcase | }}", "HELLO"),
            .init("assignment-empty-slot", "{% assign x = 'hello' | %}{{ x }}", "hello"),
            .init("assignment-interior-empty-slot", "{% assign x = 'hello' | upcase || downcase %}{{ x }}", "hello"),
            .init("output-close-round", "{{ 'X' | downcase) }}", "x", recovery: "Ignored terminal filtered closing parenthesis"),
            .init("output-leading-dash-quoted", "{{ - 'theme.css' - }}", "dash", recovery: "Interpreted leading lax dash root"),
            .init("output-leading-dash-word", "{{ - unused }}", "dash", recovery: "Interpreted leading lax dash root"),
            .init("output-leading-dash-only", "{{ - }}", "dash", recovery: "Interpreted leading lax dash root"),
            .init("output-leading-dash-filter", "{{ - unused | append: '!' }}", "dash!", recovery: "Interpreted leading lax dash root"),
            .init("output-leading-dash-trim", "A{{ - unused -}}  B", "AdashB", recovery: "Interpreted leading lax dash root")
        ]
        let ordinary: [Vector] = [
            .init("negative-number-not-dash-root", "{{ -5 }}", "-5"),
            .init("normal-output-filter", "{{ 'hello' | upcase }}", "HELLO"),
            .init("normal-assignment-filter", "{% assign x = 'hello' | upcase %}{{ x }}", "HELLO")
        ]
        let refused: [(String, String)] = [
            ("empty-base-filter", "{{ | upcase }}"),
            ("bad-filter-argument", "{{ 'x' | append: , }}"),
            ("close-round-followed-by-token", "{{ 'X' | downcase) unused }}"),
            ("close-round-doubled", "{{ 'X' | downcase)) }}"),
            ("assignment-no-output-close-round", "{% assign x = 'X' | downcase) %}{{ x }}"),
            ("echo-no-output-close-round", "{% echo 'X' | downcase) %}"),
            ("leading-dash-not-assignment", "{% assign x = - unused %}{{ x }}"),
            ("leading-dash-not-echo", "{% echo - unused %}")
        ]
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, error: String? = nil,
                    legacyReason: String? = nil, nativeReason: String? = nil,
                    legacyRoute: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            if let legacyReason { row["legacyReason"] = legacyReason }
            if let nativeReason { row["nativeReason"] = nativeReason }
            if let legacyRoute { row["legacyRoute"] = legacyRoute }
            rows.append(row)
        }
        // Keep ordinary expression comparison separate from mode-dependent
        // admission. No error is classified as a passing recovery.
        for mode in modes {
            for sample in permissive + ordinary {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .lax || ordinary.contains(where: { $0.id == sample.id }) {
                        let before = try LiquidTemplate(sample.source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(sample.source, mode: mode)
                        try require(after.template.source.utf8.elementsEqual(sample.source.utf8) &&
                                    after.template.syntaxMode == mode, "Source or mode changed")
                        stage = "inspection"
                        try require(try engine.inspect(before) == engine.inspect(after.template),
                                    "Empty slot or ignored prefix acquired inspection authority")
                        if let reason = sample.recovery {
                            try require(after.recoveries.count == 1, "Missing or duplicated recovery witness")
                            let witness = after.recoveries[0]
                            try require(witness.diagnostic == reason, "Wrong recovery reason")
                            let bytes = Array(sample.source.utf8)
                            try require(witness.span.range.lowerBound >= 0 &&
                                        witness.span.range.upperBound <= bytes.count, "Recovery outside source")
                            let fragment = String(decoding: bytes[witness.span.range], as: UTF8.self)
                            if reason == "Interpreted leading lax dash root" {
                                try require(fragment.hasPrefix("-") && !fragment.contains("|"), "Leading dash span crossed filter boundary")
                            } else {
                                try require(fragment.trimmingCharacters(in: .whitespacesAndNewlines) == ")", "Closing suffix witness differs")
                            }
                        } else {
                            try require(after.recoveries.isEmpty, "Unexpected recovery")
                        }
                        stage = "render"
                        let a = try await engine.renderWithDiagnostics(before, context: context)
                        let b = try await engine.renderWithDiagnostics(after.template, context: context)
                        let c = try await engine.render(after.template, context: context)
                        try require(a.output.utf8.elementsEqual(sample.output.utf8) &&
                                    b.output == a.output && c == a.output &&
                                    a.diagnostics.isEmpty && b.diagnostics.isEmpty, "Output or diagnostics changed")
                        let m1 = try await engine.renderWithMetrics(before, context: context)
                        let m2 = try await engine.renderWithMetrics(after.template, context: context)
                        try require(m1.metrics.renderSteps == m2.metrics.renderSteps && m1.output == m2.output, "Filter render work changed")
                        if sample.id.hasPrefix("output-leading-dash-") {
                            try require(!(try engine.inspect(after.template)).variableRoots.contains("unused"), "Inert prefix became a lookup")
                        }
                    } else {
                        legacyReason = try rejected { _ = try LiquidTemplate(sample.source, syntaxMode: mode) }
                        stage = "native rejection"
                        nativeReason = try rejected({ _ = try native(sample.source, mode: mode) }, experimental: true)
                    }
                    report(sample.id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(sample.id, mode, "failed", error: "\(stage): \(error)", legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
            for (id, source) in refused {
                var legacyReason: String?
                var nativeReason: String?
                do {
                    legacyReason = try rejected { _ = try LiquidTemplate(source, syntaxMode: mode) }
                    nativeReason = try rejected({ _ = try native(source, mode: mode) }, experimental: true)
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(id, mode, "failed", error: String(describing: error), legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
        }

        // These are explicit scope guards, not claims of legacy parity.
        for (id, source) in [
            ("leading-dash-quoted-pipe-scope", "{{ - 'x|y' }}"),
            ("leading-dash-dollar-scope", "{{ - article.$unknown }}"),
            ("leading-dash-combined-recovery-scope", "{{ - unused | append: '!' ) }}")
        ] {
            do {
                let reason = try rejected({ _ = try native(source, mode: .lax) }, experimental: true)
                try require(reason.hasPrefix("experimental unsupported:"), "Expected explicit experimental scope refusal")
                report(id, .lax, "passed", nativeReason: reason, legacyRoute: "NOT_EXECUTED_SCOPE_BOUNDARY")
            } catch {
                report(id, .lax, "failed", error: String(describing: error), legacyRoute: "NOT_EXECUTED_SCOPE_BOUNDARY")
            }
        }

        let long = "{{ - " + String(repeating: "a", count: 8192) + " |" +
            String(repeating: "|", count: 8192) + " append: '!' }}"
        do {
            let first = try native(long, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(long, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1, "Exact work boundary differs")
            try require(try await engine.render(exact.template, context: context) == "dash!", "Long inert prefix changed output")
            do {
                _ = try native(long, mode: .lax, ceiling: total - 1)
                throw FilterGrammarFailure(description: "Insufficient budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("filter-grammar-work", .lax, "passed")
        } catch { report("filter-grammar-work", .lax, "failed", error: String(describing: error)) }
        do {
            let task = Task { () -> Bool in
                do {
                    _ = try native(long, mode: .lax, checkpoint: { phase, work in
                        if phase == .expression && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await task.value, "Cancellation during prefix work was not terminal")
            let healthy = try native("{{ 'hello' || upcase }}", mode: .lax)
            try require(try await engine.render(healthy.template) == "HELLO", "Healthy reuse failed")
            report("filter-grammar-cancellation", .lax, "passed")
        } catch { report("filter-grammar-cancellation", .lax, "failed", error: String(describing: error)) }

        try require(rows.count == 77, "Control inventory changed")
        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.5B3A bounded filter grammar and leading dash only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
