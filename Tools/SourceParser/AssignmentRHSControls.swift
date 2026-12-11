// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B2A development controls: bounded assignment RHS recovery.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct AssignmentRHSFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw AssignmentRHSFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: .default,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}
private func rejection(_ operation: () throws -> Void, experimental: Bool = false) throws -> String {
    do {
        try operation()
        throw AssignmentRHSFailure(description: "Rejected input published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return "syntax: " + message
    } catch SPFailure.unsupported(let reason, _) where experimental {
        // Explicit experimental grammar refusal; not final API diagnostic parity.
        return "experimental unsupported: " + reason
    }
}
private func assignment(_ template: LiquidTemplate) throws -> (InlineString, LiquidExpression) {
    guard case .template(let nodes) = template.ast, let root = nodes.first else {
        throw AssignmentRHSFailure(description: "Root AST shape")
    }
    let node: ASTNode
    if case .liquid(let children) = root, let first = children.first { node = first }
    else { node = root }
    guard case .assign(let name, let value, _) = node else {
        throw AssignmentRHSFailure(description: "Assignment AST shape")
    }
    return (name, value)
}

@main struct AssignmentRHSControls {
    static func main() async throws {
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let engine = LiquidEngine()
        let context: LiquidObject = ["obj": ["name": "V"], "unused": "MUST NOT BE READ"]
        let suffixes: [(String, String)] = [
            ("identifier", "unused"), ("number", "1"), ("quoted", "'discarded | never'"),
            ("equals", "="), ("less", "<"), ("greater", ">"), ("exclamation", "!"), ("dash", "-")
        ]
        var samples: [(id: String, source: String, suffix: String, output: String)] = []
        for (id, suffix) in suffixes {
            samples.append(("outer-" + id, "{% assign x = false \(suffix) %}{{ x }}", suffix, "false"))
            samples.append(("liquid-" + id, "{% liquid assign x = false \(suffix)\n%}{{ x }}", suffix, "false"))
        }
        samples.append(("lookup-exclamation", "{% assign x = obj.name ! %}{{ x }}", "!", "V"))
        samples.append(("quoted-exclamation", "{% assign x = 'V' ! %}{{ x }}", "!", "V"))
        let refused: [(String, String)] = [
            ("no-base", "{% assign x = ! %}"),
            ("two-after-exclamation", "{% assign x = false ! true %}"),
            ("two-identifiers", "{% assign x = false unused extra %}"),
            ("filtered-tail", "{% assign x = false | append: '!' unused %}"),
            ("suffix-cannot-authorize-filter", "{% assign x = false ! | append: '!' %}"),
            ("standalone-dollar", "{% assign x = false $unknown %}")
        ]
        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, error: String? = nil,
                    legacyReason: String? = nil, nativeReason: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            if let legacyReason { row["legacyReason"] = legacyReason }
            if let nativeReason { row["nativeReason"] = nativeReason }
            rows.append(row)
        }
        for mode in modes {
            for sample in samples {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .lax {
                        let before = try historicalTemplate(sample.source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(sample.source, mode: mode)
                        stage = "AST and inspection"
                        let old = try assignment(before)
                        let new = try assignment(after.template)
                        try require(old.0 == new.0 && old.1 == new.1, "Assignment AST changed")
                        try require(try engine.inspect(before) == engine.inspect(after.template), "Suffix acquired inspection authority")
                        try require(after.template.source.utf8.elementsEqual(sample.source.utf8) &&
                                    after.template.syntaxMode == mode && after.recoveries.count == 1,
                                    "Source, mode or recovery count changed")
                        let recovery = after.recoveries[0]
                        let bytes = Array(sample.source.utf8)
                        try require(recovery.span.range.lowerBound >= 0 && recovery.span.range.upperBound <= bytes.count,
                                    "Recovery span outside source")
                        let discarded = String(decoding: bytes[recovery.span.range], as: UTF8.self)
                        try require(recovery.diagnostic == "Ignored single lax assignment suffix" &&
                                    discarded.trimmingCharacters(in: .whitespacesAndNewlines) == sample.suffix,
                                    "Recovery did not bind the exact discarded suffix")
                        stage = "render"
                        let a = try await engine.renderWithDiagnostics(before, context: context)
                        let b = try await engine.renderWithDiagnostics(after.template, context: context)
                        let c = try await engine.render(after.template, context: context)
                        try require(a.output == sample.output && b.output == a.output && c == a.output &&
                                    a.diagnostics.isEmpty && b.diagnostics.isEmpty, "Rendering or diagnostics changed")
                        let m1 = try await engine.renderWithMetrics(before, context: context)
                        let m2 = try await engine.renderWithMetrics(after.template, context: context)
                        try require(m1.metrics.renderSteps == m2.metrics.renderSteps && m1.output == m2.output,
                                    "Discarded token changed render work")
                    } else {
                        legacyReason = try rejection { _ = try historicalTemplate(sample.source, syntaxMode: mode) }
                        stage = "native rejection"
                        nativeReason = try rejection({ _ = try native(sample.source, mode: mode) }, experimental: true)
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
                    legacyReason = try rejection { _ = try historicalTemplate(source, syntaxMode: mode) }
                    nativeReason = try rejection({ _ = try native(source, mode: mode) }, experimental: true)
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(id, mode, "failed", error: String(describing: error), legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
            do {
                let source = "{% assign foo? = x %}"
                let a = try rejection { _ = try historicalTemplate(source, syntaxMode: mode) }
                let b = try rejection { _ = try native(source, mode: mode) }
                try require(a == "syntax: Unexpected token: identifier(foo?)" && b == a, "Predicate reason differs")
                report("predicate-target-reason", mode, "passed", legacyReason: a, nativeReason: b)
            } catch { report("predicate-target-reason", mode, "failed", error: String(describing: error)) }
        }

        let long = "{% assign x = false " + String(repeating: "a", count: 8192) + " %}{{ x }}"
        do {
            let first = try native(long, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(long, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1, "Exact work boundary differs")
            try require(try await engine.render(exact.template) == "false", "Long inert suffix changed output")
            do {
                _ = try native(long, mode: .lax, ceiling: total - 1)
                throw AssignmentRHSFailure(description: "Insufficient budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("assignment-suffix-work", .lax, "passed")
        } catch { report("assignment-suffix-work", .lax, "failed", error: String(describing: error)) }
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
            try require(await task.value, "Cancellation during suffix work was not terminal")
            let healthy = try native("{% assign x = false ! %}{{ x }}", mode: .lax)
            try require(try await engine.render(healthy.template) == "false", "Healthy reuse failed")
            report("assignment-suffix-cancellation", .lax, "passed")
        } catch { report("assignment-suffix-cancellation", .lax, "failed", error: String(describing: error)) }

        try require(rows.count == 77, "Control inventory changed")
        // SP03.5C2: frozen original lexical reason obligations; retain
        // the same observation IDs and count, strengthening the assertions.
        let requiredLexicalReasons: [String: String] = [
            "standalone-dollar/lax": "syntax: Unexpected character $ in \"x = false $unknown\"",
            "standalone-dollar/strict": "syntax: Unexpected character $ in \"x = false $unknown\"",
            "standalone-dollar/strict2": "syntax: Unexpected character $ in \"x = false $unknown\"",
            "two-identifiers/lax": "syntax: Unexpected token: identifier(unused)",
            "filtered-tail/lax": "syntax: Unexpected token: identifier(unused)",
            "outer-identifier/strict": "syntax: Unexpected token: identifier(unused)",
            "liquid-identifier/strict": "syntax: Unexpected token: identifier(unused)",
            "two-identifiers/strict": "syntax: Unexpected token: identifier(unused)",
            "filtered-tail/strict": "syntax: Unexpected token: identifier(unused)",
            "outer-number/strict": "syntax: Unexpected token: number(1.0)",
            "liquid-number/strict": "syntax: Unexpected token: number(1.0)",
            "outer-quoted/strict": "syntax: Unexpected token: string(discarded | never)",
            "liquid-quoted/strict": "syntax: Unexpected token: string(discarded | never)",
            "outer-equals/strict": "syntax: Unexpected token: ==",
            "liquid-equals/strict": "syntax: Unexpected token: ==",
            "outer-equals/strict2": "syntax: Unexpected token: ==",
            "liquid-equals/strict2": "syntax: Unexpected token: ==",
            "outer-less/strict": "syntax: Unexpected token: <",
            "liquid-less/strict": "syntax: Unexpected token: <",
            "outer-greater/strict": "syntax: Unexpected token: >",
            "liquid-greater/strict": "syntax: Unexpected token: >",
            "outer-number/strict2": "syntax: Expected end_of_string but found number",
            "liquid-number/strict2": "syntax: Expected end_of_string but found number",
            "outer-less/strict2": "syntax: Expected end_of_string but found comparison",
            "liquid-less/strict2": "syntax: Expected end_of_string but found comparison",
            "outer-greater/strict2": "syntax: Expected end_of_string but found comparison",
            "liquid-greater/strict2": "syntax: Expected end_of_string but found comparison",
            "outer-dash/strict2": "syntax: Expected end_of_string but found dash",
            "liquid-dash/strict2": "syntax: Expected end_of_string but found dash",
            "no-base/lax": "syntax: Unexpected character ! in \"x = !\"",
            "no-base/strict": "syntax: Unexpected character ! in \"x = !\"",
            "no-base/strict2": "syntax: Unexpected character ! in \"x = !\"",
            "two-after-exclamation/lax": "syntax: Unexpected character ! in \"x = false ! true\"",
            "two-after-exclamation/strict": "syntax: Unexpected character ! in \"x = false ! true\"",
            "two-after-exclamation/strict2": "syntax: Unexpected character ! in \"x = false ! true\"",
            "suffix-cannot-authorize-filter/lax": "syntax: Unexpected character ! in \"x = false ! | append: '!'\"",
            "suffix-cannot-authorize-filter/strict": "syntax: Unexpected character ! in \"x = false ! | append: '!'\"",
            "suffix-cannot-authorize-filter/strict2": "syntax: Unexpected character ! in \"x = false ! | append: '!'\"",
            "outer-exclamation/strict": "syntax: Unexpected character ! in \"x = false !\"",
            "outer-exclamation/strict2": "syntax: Unexpected character ! in \"x = false !\"",
            "lookup-exclamation/strict": "syntax: Unexpected character ! in \"x = obj.name !\"",
            "lookup-exclamation/strict2": "syntax: Unexpected character ! in \"x = obj.name !\"",
            "quoted-exclamation/strict": "syntax: Unexpected character ! in \"x = 'V' !\"",
            "quoted-exclamation/strict2": "syntax: Unexpected character ! in \"x = 'V' !\"",
            "outer-dash/strict": "syntax: Unexpected character - in \"x = false -\"",
            "liquid-exclamation/strict": "syntax: Unexpected character '!'",
            "liquid-exclamation/strict2": "syntax: Unexpected character '!'",
            "liquid-dash/strict": "syntax: Unexpected character '-'"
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
            "scope": "SP03.5B2A bounded assignment RHS recovery only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
