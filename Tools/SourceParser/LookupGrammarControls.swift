// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B3B controls: terminal digit-leading and bare-root lookups.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct LookupGrammarFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw LookupGrammarFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, profile: LiquidExtensionProfile = .standard,
                    ceiling: Int? = nil, limits: LiquidLimits = .default,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode, extensionProfile: profile)
}
private func rejected(_ operation: () throws -> Void, experimental: Bool = false) throws -> String {
    do {
        try operation()
        throw LookupGrammarFailure(description: "Rejected input published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return "syntax: " + message
    } catch SPFailure.unsupported(let reason, _) where experimental {
        return "experimental unsupported: " + reason
    }
}
private func outputExpression(_ template: LiquidTemplate) throws -> LiquidExpression {
    guard case .template(let nodes) = template.ast, nodes.count == 1,
          case .output(let expression, _) = nodes[0] else {
        throw LookupGrammarFailure(description: "Output AST shape")
    }
    return expression
}
private struct Vector {
    let id: String
    let source: String
    let output: String
    let admitted: [LiquidSyntaxMode]
    let recovery: String?
    let fragment: String?
}

@main struct LookupGrammarControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let key = String(repeating: "1234567890", count: 100)
        let context: LiquidObject = [
            "123abc": "word", "123foo": ["bar": "yes", "nest": ["leaf": "nested"]],
            "obj": ["bar": "yes"], "foo": "bar", "bar": "B", key: "ok"
        ]
        let digitReason = "Interpreted digit-leading lax root"
        let bracketReason = "Recovered terminal bare bracket lookup"
        let vectors: [Vector] = [
            .init(id: "digit-root", source: "{{ 123abc }}", output: "word",
                  admitted: [.lax], recovery: digitReason, fragment: "123abc"),
            .init(id: "digit-dot", source: "{{ 123foo.bar }}", output: "yes",
                  admitted: [.lax], recovery: digitReason, fragment: "123foo"),
            .init(id: "digit-dot-chain", source: "{{ 123foo.nest.leaf }}", output: "nested",
                  admitted: [.lax], recovery: digitReason, fragment: "123foo"),
            .init(id: "bare-quoted-missing-close", source: "{{['foo'}}", output: "bar",
                  admitted: [.lax], recovery: bracketReason, fragment: "['foo'"),
            .init(id: "bare-nested-missing-close", source: "{{[['foo']}}", output: "bar",
                  admitted: [.lax], recovery: bracketReason, fragment: "[['foo']"),
            .init(id: "bare-dynamic-missing-close", source: "{{[foo}}", output: "bar",
                  admitted: [.lax], recovery: bracketReason, fragment: "[foo"),
            .init(id: "bare-long-key-missing-close", source: "{{[['\(key)']}}", output: "ok",
                  admitted: [.lax], recovery: bracketReason, fragment: "[['\(key)']"),
            .init(id: "bare-nested-complete", source: "{{[['foo']]}}", output: "B",
                  admitted: [.lax, .strict], recovery: nil, fragment: nil),
            .init(id: "ordinary-integer", source: "{{ 123 }}", output: "123",
                  admitted: modes, recovery: nil, fragment: nil),
            .init(id: "ordinary-negative", source: "{{ -5 }}", output: "-5",
                  admitted: modes, recovery: nil, fragment: nil),
            .init(id: "ordinary-dot", source: "{{ obj.bar }}", output: "yes",
                  admitted: modes, recovery: nil, fragment: nil),
            .init(id: "ordinary-bracket", source: "{{ obj['bar'] }}", output: "yes",
                  admitted: modes, recovery: nil, fragment: nil),
            .init(id: "ordinary-dynamic-bracket", source: "{{ obj[foo] }}", output: "yes",
                  admitted: modes, recovery: nil, fragment: nil)
        ]
        let refusals: [(String, String)] = [
            ("bare-missing-close-filter", "{{['foo' | upcase }}"),
            ("named-missing-close-quoted", "{{ obj['bar' }}"),
            ("named-missing-close-dynamic", "{{ obj[foo }}"),
            ("digit-missing-dot-property", "{{ 123foo. }}")
        ]
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String,
                    error: String? = nil, legacyReason: String? = nil, nativeReason: String? = nil,
                    legacyRoute: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            if let legacyReason { row["legacyReason"] = legacyReason }
            if let nativeReason { row["nativeReason"] = nativeReason }
            if let legacyRoute { row["legacyRoute"] = legacyRoute }
            rows.append(row)
        }
        for mode in modes {
            for sample in vectors {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if sample.admitted.contains(mode) {
                        let before = try historicalTemplate(sample.source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(sample.source, mode: mode)
                        stage = "AST and inspection"
                        try require(try outputExpression(before) == outputExpression(after.template), "Lookup AST differs")
                        try require(try engine.inspect(before) == engine.inspect(after.template), "Inspection differs")
                        try require(after.template.source.utf8.elementsEqual(sample.source.utf8) &&
                                    after.template.syntaxMode == mode, "Source or mode changed")
                        if let reason = sample.recovery {
                            try require(after.recoveries.count == 1, "Missing or duplicated recovery witness")
                            let witness = after.recoveries[0]
                            let bytes = Array(sample.source.utf8)
                            try require(witness.span.range.lowerBound >= 0 &&
                                        witness.span.range.upperBound <= bytes.count, "Recovery outside source")
                            let fragment = String(decoding: bytes[witness.span.range], as: UTF8.self)
                            try require(witness.diagnostic == reason &&
                                        fragment.trimmingCharacters(in: .whitespacesAndNewlines) == sample.fragment,
                                        "Recovery reason or source fragment differs")
                        } else {
                            try require(after.recoveries.isEmpty, "Unexpected recovery")
                        }
                        stage = "render"
                        let a = try await engine.renderWithDiagnostics(before, context: context)
                        let b = try await engine.renderWithDiagnostics(after.template, context: context)
                        let c = try await engine.render(after.template, context: context)
                        try require(a.output == sample.output && b.output == a.output && c == a.output &&
                                    a.diagnostics.isEmpty && b.diagnostics.isEmpty, "Output or diagnostics changed")
                        let m1 = try await engine.renderWithMetrics(before, context: context)
                        let m2 = try await engine.renderWithMetrics(after.template, context: context)
                        try require(m1.metrics.renderSteps == m2.metrics.renderSteps && m1.output == m2.output,
                                    "Render work differs")
                    } else {
                        legacyReason = try rejected { _ = try historicalTemplate(sample.source, syntaxMode: mode) }
                        stage = "native rejection"
                        nativeReason = try rejected({ _ = try native(sample.source, mode: mode) }, experimental: true)
                    }
                    report(sample.id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(sample.id, mode, "failed", error: "\(stage): \(error)",
                           legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
            for (id, source) in refusals {
                var legacyReason: String?
                var nativeReason: String?
                do {
                    legacyReason = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                    nativeReason = try rejected({ _ = try native(source, mode: mode) }, experimental: true)
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(id, mode, "failed", error: String(describing: error),
                           legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
        }

        // D1A preserves the five historical identities/source bytes but
        // replaces their native-only guards with actual parity obligations.
        // Each row includes both profiles and the two strict neighbours.
        let scopeLookupContext: LiquidObject = [
            "123abc": ["key": "direct"], "123foo": ["bar": ["key": "dotted"]],
            "hidden": ["v": "key"]
        ]
        let scope: [(String, String, String, String, String, LiquidObject)] = [
            ("digit-bracket-tail-scope", "{{ 123abc[hidden.v] }}", "direct", digitReason, "123abc", scopeLookupContext),
            ("digit-filter-tail-scope", "{{ 123abc | upcase }}", "WORD", digitReason, "123abc", context),
            ("digit-dot-bracket-tail-scope", "{{ 123foo.bar[hidden.v] }}", "dotted", digitReason, "123foo", scopeLookupContext),
            ("digit-dot-filter-tail-scope", "{{ 123foo.bar | upcase }}", "YES", digitReason, "123foo", context),
            ("two-missing-bare-closes-scope", "{{[['foo'}}", "bar", bracketReason, "[['foo'", context)
        ]
        let profiles: [(String, LiquidExtensionProfile)] = [("standard", .standard), ("closedSystemV1", .closedSystemV1)]
        for (id, source, output, reason, fragment, input) in scope {
            var evidence: [[String: Any]] = []
            do {
                for (profileName, profile) in profiles {
                    let before = try historicalTemplate(source, syntaxMode: .lax, extensionProfile: profile)
                    let after = try native(source, mode: .lax, profile: profile)
                    try require(try outputExpression(before) == outputExpression(after.template), "D1A lookup AST differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "D1A lookup inspection differs")
                    try require(after.template.source.utf8.elementsEqual(source.utf8) &&
                                after.template.syntaxMode == .lax && after.template.extensionProfile == profile,
                                "D1A source or policy changed")
                    try require(after.recoveries.count == 1, "D1A lookup recovery count")
                    let witness = after.recoveries[0]
                    let bytes = Array(source.utf8)
                    try require(witness.span.range.lowerBound >= 0 &&
                                witness.span.range.upperBound <= bytes.count, "D1A witness outside source")
                    try require(witness.diagnostic == reason &&
                                String(decoding: bytes[witness.span.range], as: UTF8.self) == fragment,
                                "D1A exact lookup witness differs")
                    let a = try await engine.renderWithDiagnostics(before, context: input)
                    let b = try await engine.renderWithDiagnostics(after.template, context: input)
                    let c = try await engine.render(after.template, context: input)
                    try require(a.output == output && b.output == a.output && c == a.output &&
                                a.diagnostics.isEmpty && b.diagnostics.isEmpty, "D1A lookup output or diagnostics differ")
                    let m1 = try await engine.renderWithMetrics(before, context: input)
                    let m2 = try await engine.renderWithMetrics(after.template, context: input)
                    try require(m1.metrics.renderSteps == m2.metrics.renderSteps &&
                                m1.output == m2.output, "D1A lookup render work differs")
                    let total = after.work.reduce(0, +)
                    let exact = try native(source, mode: .lax, profile: profile, ceiling: total)
                    try require(exact.work == after.work && exact.recoveries.count == 1, "D1A exact work differs")
                    do {
                        _ = try native(source, mode: .lax, profile: profile, ceiling: total - 1)
                        throw LookupGrammarFailure(description: "D1A lookup budget published AST")
                    } catch LiquidError.limitExceeded("parseWork") { }
                    evidence.append(["mode": "lax", "profile": profileName, "legacyAdmission": "accepted",
                                     "nativeAdmission": "accepted", "output": a.output,
                                     "recovery": reason, "fragment": fragment, "work": total])
                    for mode: LiquidSyntaxMode in [.strict, .strict2] {
                        let old = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        let new = try rejected({ _ = try native(source, mode: mode, profile: profile) }, experimental: true)
                        evidence.append(["mode": mode.rawValue, "profile": profileName, "legacyAdmission": "rejected",
                                         "nativeAdmission": "rejected", "legacyReason": old, "nativeReason": new])
                    }
                }
                try require(evidence.count == 6, "D1A scope mode/profile coverage")
                report(id, .lax, "passed")
            } catch {
                report(id, .lax, "failed", error: String(describing: error))
            }
            rows[rows.count - 1]["scopeEvidence"] = evidence
            rows[rows.count - 1]["historicalScope"] = "D1A_BASELINE_NATIVE_ONLY_TO_PARITY"
        }
        for (id, profile) in [("digit-dot-standard-system-gate", LiquidExtensionProfile.standard),
                              ("digit-dot-unknown-system-gate", LiquidExtensionProfile.closedSystemV1)] {
            let source = "{{ 123foo.$unknown }}"
            var legacyReason: String?
            var nativeReason: String?
            do {
                legacyReason = try rejected { _ = try historicalTemplate(source, syntaxMode: .lax, extensionProfile: profile) }
                nativeReason = try rejected { _ = try native(source, mode: .lax, profile: profile) }
                report(id, .lax, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
            } catch {
                report(id, .lax, "failed", error: String(describing: error),
                       legacyReason: legacyReason, nativeReason: nativeReason)
            }
        }

        let longRoot = String(repeating: "1", count: 8192) + "foo"
        let long = "{{ " + longRoot + ".bar }}"
        do {
            let first = try native(long, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(long, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1, "Exact work boundary differs")
            let input: LiquidObject = [longRoot: ["bar": "V"]]
            try require(try await engine.render(exact.template, context: input) == "V", "Long digit root changed lookup")
            do {
                _ = try native(long, mode: .lax, ceiling: total - 1)
                throw LookupGrammarFailure(description: "Insufficient budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("lookup-work", .lax, "passed")
        } catch { report("lookup-work", .lax, "failed", error: String(describing: error)) }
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
            try require(await task.value, "Cancellation during lookup scan was not terminal")
            let healthy = try native("{{ 123foo.bar }}", mode: .lax)
            try require(try await engine.render(healthy.template, context: context) == "yes", "Healthy reuse failed")
            report("lookup-cancellation", .lax, "passed")
        } catch { report("lookup-cancellation", .lax, "failed", error: String(describing: error)) }
        do {
            let deep = "{{ 123foo" + String(repeating: ".bar", count: 16) + " }}"
            do {
                _ = try native(deep, mode: .lax, limits: .init(nestingDepth: 8))
                throw LookupGrammarFailure(description: "Lookup exceeded depth and published AST")
            } catch LiquidError.limitExceeded("nestingDepth") { }
            report("digit-lookup-depth", .lax, "passed")
        } catch { report("digit-lookup-depth", .lax, "failed", error: String(describing: error)) }

        try require(rows.count == 61, "Control inventory changed")
        // SP03.5C2: frozen original lexical reason obligations; retain
        // the same observation IDs and count, strengthening the assertions.
        let requiredLexicalReasons: [String: String] = [
            "digit-dot-standard-system-gate/lax": "syntax: Unexpected character $ in \"{{ 123foo.$unknown }}\"",
            "bare-missing-close-filter/lax": "syntax: Expected close_square but found pipe in \"{{['foo' | upcase }}\"",
            "bare-missing-close-filter/strict": "syntax: Expected close_square but found pipe in \"{{['foo' | upcase }}\"",
            "named-missing-close-quoted/lax": "syntax: Expected close_square but found end_of_string in \"{{ obj['bar' }}\"",
            "named-missing-close-quoted/strict": "syntax: Expected close_square but found end_of_string in \"{{ obj['bar' }}\"",
            "named-missing-close-quoted/strict2": "syntax: Expected close_square but found end_of_string in \"{{ obj['bar' }}\"",
            "named-missing-close-dynamic/lax": "syntax: Expected close_square but found end_of_string in \"{{ obj[foo }}\"",
            "named-missing-close-dynamic/strict": "syntax: Expected close_square but found end_of_string in \"{{ obj[foo }}\"",
            "named-missing-close-dynamic/strict2": "syntax: Expected close_square but found end_of_string in \"{{ obj[foo }}\"",
            "bare-quoted-missing-close/strict": "syntax: Expected close_square but found end_of_string in \"{{['foo'}}\"",
            "bare-nested-missing-close/strict": "syntax: Expected close_square but found end_of_string in \"{{[['foo']}}\"",
            "bare-dynamic-missing-close/strict": "syntax: Expected close_square but found end_of_string in \"{{[foo}}\"",
            "bare-long-key-missing-close/strict": "syntax: Expected close_square but found end_of_string in \"{{[['1234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890']}}\"",
            "digit-missing-dot-property/lax": "syntax: Unexpected token: }}",
            "digit-root/strict": "syntax: Unexpected token: identifier(abc)",
            "digit-dot/strict": "syntax: Unexpected token: identifier(foo)",
            "digit-dot-chain/strict": "syntax: Unexpected token: identifier(foo)",
            "digit-missing-dot-property/strict": "syntax: Unexpected token: identifier(foo)"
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
            "scope": "SP03.5B3B bounded terminal lookup grammar only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
