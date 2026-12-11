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
private func native(_ text: String, mode: LiquidSyntaxMode, profile: LiquidExtensionProfile = .standard,
                    ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: .default,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode, extensionProfile: profile)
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
        // SP03.5C1: these exact reason strings were frozen from the
        // verified e8bffe53 archive, not regenerated from a new parser.
        // Existing row identities/count and all positive assertions remain.
        let requiredReasons: [String: String] = [
            "output-close-round/strict2": "syntax: Expected end_of_string but found close_round",
            "close-round-followed-by-token/strict2": "syntax: Expected end_of_string but found close_round",
            "close-round-doubled/strict2": "syntax: Expected end_of_string but found close_round",
            "assignment-no-output-close-round/strict2": "syntax: Expected end_of_string but found close_round",
            "echo-no-output-close-round/strict2": "syntax: Expected end_of_string but found close_round",
            "output-terminal-empty-slot/strict2": "syntax: Expected id but found end_of_string",
            "output-filter-terminal-pipe/strict2": "syntax: Expected id but found end_of_string",
            "assignment-empty-slot/strict2": "syntax: Expected id but found end_of_string",
            "assignment-empty-slot/strict": "syntax: Unexpected token: %}",
            "close-round-followed-by-token/lax": "syntax: Unexpected token: )",
            "close-round-doubled/lax": "syntax: Unexpected token: )",
            "assignment-no-output-close-round/lax": "syntax: Unexpected token: )",
            "echo-no-output-close-round/lax": "syntax: Unexpected token: )",
            "output-close-round/strict": "syntax: Unexpected token: )",
            "close-round-followed-by-token/strict": "syntax: Unexpected token: )",
            "close-round-doubled/strict": "syntax: Unexpected token: )",
            "assignment-no-output-close-round/strict": "syntax: Unexpected token: )",
            "echo-no-output-close-round/strict": "syntax: Unexpected token: )",
            "bad-filter-argument/lax": "syntax: Unexpected token: ,",
            "bad-filter-argument/strict": "syntax: Unexpected token: ,",
            "empty-base-filter/lax": "syntax: Unexpected token: |",
            "output-leading-empty-slot/strict": "syntax: Unexpected token: |",
            "output-interior-empty-slot/strict": "syntax: Unexpected token: |",
            "output-only-empty-slots/strict": "syntax: Unexpected token: |",
            "assignment-interior-empty-slot/strict": "syntax: Unexpected token: |",
            "empty-base-filter/strict": "syntax: Unexpected token: |",
            "output-leading-empty-slot/strict2": "syntax: Unexpected token: |",
            "output-interior-empty-slot/strict2": "syntax: Unexpected token: |",
            "output-only-empty-slots/strict2": "syntax: Unexpected token: |",
            "assignment-interior-empty-slot/strict2": "syntax: Unexpected token: |",
            "output-terminal-empty-slot/strict": "syntax: Unexpected token: }}",
            "output-filter-terminal-pipe/strict": "syntax: Unexpected token: }}",
            "bad-filter-argument/strict2": "syntax: [:comma, \",\"] is not a valid expression",
            "output-leading-dash-quoted/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "output-leading-dash-word/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "output-leading-dash-only/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "output-leading-dash-filter/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "output-leading-dash-trim/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "leading-dash-not-assignment/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "leading-dash-not-echo/strict2": "syntax: [:dash, \"-\"] is not a valid expression",
            "empty-base-filter/strict2": "syntax: [:pipe, \"|\"] is not a valid expression"
        ]
        try require(requiredReasons.count == 41, "Frozen diagnostic inventory changed")
        func requireReason(_ id: String, _ mode: LiquidSyntaxMode, _ legacy: String?, _ current: String?) throws {
            if let expected = requiredReasons[id + "/" + mode.rawValue] {
                try require(legacy == expected && current == expected,
                            "Frozen reason mismatch; expected \(expected), legacy \(legacy ?? "missing"), native \(current ?? "missing")")
            }
        }
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, error: String? = nil,
                    legacyReason: String? = nil, nativeReason: String? = nil,
                    legacyRoute: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            if let legacyReason { row["legacyReason"] = legacyReason }
            if let nativeReason { row["nativeReason"] = nativeReason }
            if let legacyRoute { row["legacyRoute"] = legacyRoute }
            if let reason = requiredReasons[id + "/" + mode.rawValue] {
                row["requiredReason"] = reason
            }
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
                        let before = try historicalTemplate(sample.source, syntaxMode: mode)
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
                        legacyReason = try rejected { _ = try historicalTemplate(sample.source, syntaxMode: mode) }
                        stage = "native rejection"
                        nativeReason = try rejected({ _ = try native(sample.source, mode: mode) }, experimental: true)
                    }
                    try requireReason(sample.id, mode, legacyReason, nativeReason)
                    report(sample.id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(sample.id, mode, "failed", error: "\(stage): \(error)", legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
            for (id, source) in refused {
                var legacyReason: String?
                var nativeReason: String?
                do {
                    legacyReason = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                    nativeReason = try rejected({ _ = try native(source, mode: mode) }, experimental: true)
                    try requireReason(id, mode, legacyReason, nativeReason)
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(id, mode, "failed", error: String(describing: error), legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
        }

        // D1A: two of the three historical scope guards now require
        // actual legacy/native parity, not merely a native rejection.
        let profiles: [(String, LiquidExtensionProfile)] = [("standard", .standard), ("closedSystemV1", .closedSystemV1)]
        for (id, source, output, reasons, fragments) in [
            ("leading-dash-dollar-scope", "{{ - article.$unknown }}", "dash",
             ["Interpreted leading lax dash root"], ["- article.$unknown "]),
            ("leading-dash-combined-recovery-scope", "{{ - unused | append: '!' ) }}", "dash!",
             ["Interpreted leading lax dash root", "Ignored terminal filtered closing parenthesis"], ["- unused ", ") "])
        ] {
            var evidence: [[String: Any]] = []
            do {
                for (profileName, profile) in profiles {
                    let before = try historicalTemplate(source, syntaxMode: .lax, extensionProfile: profile)
                    let after = try native(source, mode: .lax, profile: profile)
                    guard case .template(let oldNodes) = before.ast, oldNodes.count == 1,
                          case .output(let oldExpression, _) = oldNodes[0],
                          case .template(let newNodes) = after.template.ast, newNodes.count == 1,
                          case .output(let newExpression, _) = newNodes[0] else {
                        throw FilterGrammarFailure(description: "D1A output AST shape")
                    }
                    try require(oldExpression == newExpression, "D1A leading dash AST differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "D1A inspection differs")
                    try require(!(try engine.inspect(after.template)).variableRoots.contains("article") &&
                                !(try engine.inspect(after.template)).variableRoots.contains("unused"),
                                "Inert prefix acquired lookup authority")
                    try require(after.template.source.utf8.elementsEqual(source.utf8) &&
                                after.template.syntaxMode == .lax && after.template.extensionProfile == profile,
                                "D1A source or policy changed")
                    try require(after.recoveries.map(\.diagnostic) == reasons, "D1A dash witness reasons differ")
                    let bytes = Array(source.utf8)
                    var previousEnd = 0
                    var actual: [String] = []
                    for witness in after.recoveries {
                        let range = witness.span.range
                        try require(range.lowerBound >= previousEnd && !range.isEmpty &&
                                    range.upperBound <= bytes.count, "D1A recovery ownership differs")
                        actual.append(String(decoding: bytes[range], as: UTF8.self))
                        previousEnd = range.upperBound
                    }
                    try require(actual == fragments, "D1A exact dash recovery fragments differ")
                    let a = try await engine.renderWithDiagnostics(before, context: context)
                    let b = try await engine.renderWithDiagnostics(after.template, context: context)
                    let c = try await engine.render(after.template, context: context)
                    try require(a.output == output && b.output == a.output && c == a.output &&
                                a.diagnostics.isEmpty && b.diagnostics.isEmpty, "D1A dash output or diagnostics differ")
                    let m1 = try await engine.renderWithMetrics(before, context: context)
                    let m2 = try await engine.renderWithMetrics(after.template, context: context)
                    try require(m1.metrics.renderSteps == m2.metrics.renderSteps &&
                                m1.output == m2.output, "D1A dash render work differs")
                    let total = after.work.reduce(0, +)
                    let exact = try native(source, mode: .lax, profile: profile, ceiling: total)
                    try require(exact.work == after.work && exact.recoveries.map(\.diagnostic) == reasons,
                                "D1A exact dash work differs")
                    do {
                        _ = try native(source, mode: .lax, profile: profile, ceiling: total - 1)
                        throw FilterGrammarFailure(description: "D1A dash budget published AST")
                    } catch LiquidError.limitExceeded("parseWork") { }
                    evidence.append(["mode": "lax", "profile": profileName, "legacyAdmission": "accepted",
                                     "nativeAdmission": "accepted", "output": a.output,
                                     "recoveries": reasons, "fragments": actual, "work": total])
                    for mode: LiquidSyntaxMode in [.strict, .strict2] {
                        let old = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        let new = try rejected({ _ = try native(source, mode: mode, profile: profile) }, experimental: true)
                        evidence.append(["mode": mode.rawValue, "profile": profileName, "legacyAdmission": "rejected",
                                         "nativeAdmission": "rejected", "legacyReason": old, "nativeReason": new])
                    }
                }
                try require(evidence.count == 6, "D1A scope mode/profile coverage")
                report(id, .lax, "passed")
            } catch { report(id, .lax, "failed", error: String(describing: error)) }
            rows[rows.count - 1]["scopeEvidence"] = evidence
            rows[rows.count - 1]["historicalScope"] = "D1A_BASELINE_NATIVE_ONLY_TO_PARITY"
        }

        // Freeze the actual D1B-owner characterization, not a newly
        // generated expectation. This original scope is rejection parity.
        do {
            let id = "leading-dash-quoted-pipe-scope"
            let source = "{{ - 'x|y' }}"
            func expected(_ mode: LiquidSyntaxMode) -> String {
                switch mode {
                case .lax: return "syntax: Unterminated string literal"
                case .strict: return "syntax: Unexpected character - in \"{{ - 'x|y' }}\""
                case .strict2: return "syntax: [:dash, \"-\"] is not a valid expression"
                }
            }
            var evidence: [[String: Any]] = []
            var laxLegacy: String?
            var laxNative: String?
            do {
                for (profileName, profile) in profiles {
                    for mode in modes {
                        let required = expected(mode)
                        let old = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        let new = try rejected { _ = try native(source, mode: mode, profile: profile) }
                        try require(old == required && new == required,
                                    "Frozen D1B dash reason mismatch: \(required) / \(old) / \(new)")
                        if mode == .lax && profile == .standard { laxLegacy = old; laxNative = new }
                        evidence.append(["mode": mode.rawValue, "profile": profileName, "legacyAdmission": "rejected",
                                         "nativeAdmission": "rejected", "requiredReason": required,
                                         "legacyReason": old, "nativeReason": new])
                    }
                }
                try require(evidence.count == 6 && laxLegacy != nil && laxNative != nil,
                            "D1B dash scope mode/profile coverage")
                report(id, .lax, "passed", legacyReason: laxLegacy, nativeReason: laxNative)
            } catch {
                report(id, .lax, "failed", error: String(describing: error),
                       legacyReason: laxLegacy, nativeReason: laxNative)
            }
            rows[rows.count - 1]["scopeEvidence"] = evidence
            rows[rows.count - 1]["historicalScope"] = "D1B_QUOTE_NATIVE_ONLY_TO_PARITY"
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
        let exactRows = rows.filter { $0["requiredReason"] != nil }
        let exactKeys = Set(exactRows.compactMap { row -> String? in
            guard let id = row["id"] as? String, let mode = row["mode"] as? String else { return nil }
            return id + "/" + mode
        })
        try require(exactRows.count == requiredReasons.count && exactKeys == Set(requiredReasons.keys),
                    "Missing or duplicate frozen diagnostic obligation")
        // SP03.5C2: frozen original lexical reason obligations; retain
        // the same observation IDs and count, strengthening the assertions.
        let requiredLexicalReasons: [String: String] = [
            "leading-dash-not-assignment/lax": "syntax: Unexpected character - in \"x = - unused\"",
            "leading-dash-not-assignment/strict": "syntax: Unexpected character - in \"x = - unused\"",
            "leading-dash-not-echo/lax": "syntax: Unexpected character - in \"{{- unused }}\"",
            "leading-dash-not-echo/strict": "syntax: Unexpected character - in \"{{- unused }}\"",
            "output-leading-dash-filter/strict": "syntax: Unexpected character - in \"{{ - unused | append: '!' }}\"",
            "output-leading-dash-only/strict": "syntax: Unexpected character - in \"{{ - }}\"",
            "output-leading-dash-quoted/strict": "syntax: Unexpected character - in \"{{ - 'theme.css' - }}\"",
            "output-leading-dash-trim/strict": "syntax: Unexpected character - in \"{{ - unused }}\"",
            "output-leading-dash-word/strict": "syntax: Unexpected character - in \"{{ - unused }}\""
        ]
        var lexicalKeys = Set<String>()
        for index in rows.indices {
            guard let id = rows[index]["id"] as? String,
                  let mode = rows[index]["mode"] as? String else { continue }
            let key = id + "/" + mode
            guard let expected = requiredLexicalReasons[key] else { continue }
            try require(lexicalKeys.insert(key).inserted, "Duplicate frozen lexical obligation")
            rows[index]["requiredReason"] = expected
            if (rows[index]["legacyReason"] as? String) != expected ||
                (rows[index]["nativeReason"] as? String) != expected {
                rows[index]["status"] = "failed"
                let old = (rows[index]["legacyReason"] as? String) ?? "missing"
                let new = (rows[index]["nativeReason"] as? String) ?? "missing"
                rows[index]["error"] = "Frozen lexical reason mismatch; expected \(expected), legacy \(old), native \(new)"
            }
        }
        try require(lexicalKeys == Set(requiredLexicalReasons.keys), "Missing frozen lexical obligation")
        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.5B3A bounded filter grammar and leading dash only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
