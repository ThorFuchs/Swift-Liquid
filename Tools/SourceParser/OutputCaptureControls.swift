// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B2B development controls: bounded output, echo and capture.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct OutputCaptureFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw OutputCaptureFailure(description: why) }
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
        throw OutputCaptureFailure(description: "Rejected input published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return "syntax: " + message
    } catch SPFailure.unsupported(let reason, _) where experimental {
        return "experimental unsupported: " + reason
    }
}
private func outputExpression(_ template: LiquidTemplate) throws -> LiquidExpression {
    guard case .template(let nodes) = template.ast, nodes.count == 1,
          case .output(let expression, _) = nodes[0] else {
        throw OutputCaptureFailure(description: "Output AST shape")
    }
    return expression
}
private func captureName(_ template: LiquidTemplate) throws -> InlineString {
    guard case .template(let nodes) = template.ast, let first = nodes.first,
          case .capture(let name, _) = first else {
        throw OutputCaptureFailure(description: "Capture AST shape")
    }
    return name
}
private func emptyEcho(_ template: LiquidTemplate) throws {
    guard case .template(let nodes) = template.ast, nodes.count == 1,
          case .echo(let expression, let location) = nodes[0] else {
        throw OutputCaptureFailure(description: "Empty echo AST shape")
    }
    try require(expression == .literal(.string(InlineString(""))) && location == nil,
                "Empty echo must retain empty string and absent location")
}

@main struct OutputCaptureControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let context: LiquidObject = ["value": false, "unused": "MUST NOT BE READ", "obj": ["name": "V"]]
        let suffixes: [(String, String)] = [
            ("identifier", "unused"), ("number", "1"), ("quoted", "'discarded | never'"),
            ("equals", "="), ("less", "<"), ("greater", ">"), ("exclamation", "!"), ("dash", "-")
        ]
        var outputs: [(id: String, source: String, suffix: String, output: String)] = []
        for (id, suffix) in suffixes {
            outputs.append((id, "{{ value \(suffix) }}", suffix, "false"))
        }
        outputs.append(("lookup-dash", "{{ obj.name - }}", "-", "V"))
        let refused: [(String, String)] = [
            ("no-base", "{{ ! }}"),
            ("two-identifiers", "{{ value unused extra }}"),
            ("filtered-tail", "{{ value | append: '!' unused }}"),
            ("double-equals", "{{ value == }}"),
            ("comparison", "{{ value <= }}"),
            ("standalone-dollar", "{{ value $unknown }}"),
            ("echo-no-suffix-authority", "{% echo value unused %}"),
            ("echo-no-punctuation-authority", "{% echo value ! %}")
        ]
        let echoes: [(String, String, String)] = [
            ("empty-echo", "{% echo %}", ""),
            ("empty-echo-trim", "A {%- echo -%} B", "AB"),
            ("empty-echo-liquid", "A{% liquid\n echo\n %}B", "AB")
        ]
        let captures: [(String, String)] = [
            ("0", "0"), ("3.9", "3"), ("-0.9", "0"), ("-3.9", "-3")
        ]
        // No legacy execution for these values: Int(Double) may trap.
        let unsafeCaptures = [("int-max", String(Int.max)), ("int-max-decimal", String(Int.max) + ".0")]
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
        for mode in modes {
            for sample in outputs {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .lax {
                        let before = try historicalTemplate(sample.source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(sample.source, mode: mode)
                        stage = "AST and inspection"
                        try require(try outputExpression(before) == outputExpression(after.template), "Output AST changed")
                        try require(try engine.inspect(before) == engine.inspect(after.template), "Suffix acquired inspection authority")
                        try require(after.template.source.utf8.elementsEqual(sample.source.utf8) &&
                                    after.template.syntaxMode == mode && after.recoveries.count == 1,
                                    "Source, mode or recovery count changed")
                        let recovery = after.recoveries[0]
                        let bytes = Array(sample.source.utf8)
                        try require(recovery.span.range.lowerBound >= 0 && recovery.span.range.upperBound <= bytes.count,
                                    "Recovery span outside source")
                        let discarded = String(decoding: bytes[recovery.span.range], as: UTF8.self)
                        let reason = sample.suffix == "!" ? "Ignored standalone exclamation suffix" : "Ignored single lax output suffix"
                        try require(recovery.diagnostic == reason &&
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
                    report("output-" + sample.id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report("output-" + sample.id, mode, "failed", error: "\(stage): \(error)", legacyReason: legacyReason, nativeReason: nativeReason)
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
            for (id, source, expected) in echoes {
                do {
                    let before = try historicalTemplate(source, syntaxMode: mode)
                    let after = try native(source, mode: mode)
                    if id == "empty-echo" {
                        try emptyEcho(before)
                        try emptyEcho(after.template)
                    }
                    let a = try await engine.renderWithDiagnostics(before)
                    let b = try await engine.renderWithDiagnostics(after.template)
                    let c = try await engine.render(after.template)
                    try require(a.output == expected && b.output == expected && c == expected &&
                                a.diagnostics.isEmpty && b.diagnostics.isEmpty &&
                                after.template.source.utf8.elementsEqual(source.utf8) && after.recoveries.isEmpty,
                                "Empty echo output or source differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "Empty echo inspection differs")
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", error: String(describing: error)) }
            }
            for (number, expected) in captures {
                let source = "{% capture \(number) %}X{% endcapture %}Z"
                let id = "capture-safe-" + number
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .strict2 {
                        legacyReason = try rejection { _ = try historicalTemplate(source, syntaxMode: mode) }
                        nativeReason = try rejection { _ = try native(source, mode: mode) }
                        try require(legacyReason == nativeReason && nativeReason == "syntax: Expected id but found number",
                                    "Numeric capture strict2 rejection differs")
                    } else {
                        let before = try historicalTemplate(source, syntaxMode: mode)
                        let after = try native(source, mode: mode)
                        let a = try captureName(before)
                        let b = try captureName(after.template)
                        try require(a == b && b.string == expected && after.recoveries.isEmpty, "Capture name differs")
                        try require(try await engine.render(before) == "Z", "Legacy capture output differs")
                        try require(try await engine.render(after.template) == "Z", "Native capture output differs")
                        try require(after.template.source == source, "Capture source differs")
                    }
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch { report(id, mode, "failed", error: String(describing: error), legacyReason: legacyReason, nativeReason: nativeReason) }
            }
            for (id, number) in unsafeCaptures {
                let source = "{% capture \(number) %}X{% endcapture %}"
                var nativeReason: String?
                do {
                    nativeReason = try rejection { _ = try native(source, mode: mode) }
                    let expected = mode == .strict2 ? "syntax: Expected id but found number" : "syntax: Numeric capture target outside safe Int conversion domain"
                    try require(nativeReason == expected, "Unsafe capture rejection differs")
                    report("capture-unsafe-" + id, mode, "passed", nativeReason: nativeReason,
                           legacyRoute: "NOT_EXECUTED_UNSAFE_CONVERSION")
                } catch {
                    report("capture-unsafe-" + id, mode, "failed", error: String(describing: error),
                           nativeReason: nativeReason, legacyRoute: "NOT_EXECUTED_UNSAFE_CONVERSION")
                }
            }
        }
        let long = "{{ value " + String(repeating: "a", count: 8192) + " }}"
        do {
            let first = try native(long, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(long, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1, "Exact work boundary differs")
            try require(try await engine.render(exact.template, context: context) == "false", "Inert suffix changed output")
            do {
                _ = try native(long, mode: .lax, ceiling: total - 1)
                throw OutputCaptureFailure(description: "Insufficient budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("output-suffix-work", .lax, "passed")
        } catch { report("output-suffix-work", .lax, "failed", error: String(describing: error)) }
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
            let healthy = try native("{{ value unused }}", mode: .lax)
            try require(try await engine.render(healthy.template, context: context) == "false", "Healthy reuse failed")
            report("output-suffix-cancellation", .lax, "passed")
        } catch { report("output-suffix-cancellation", .lax, "failed", error: String(describing: error)) }

        try require(rows.count == 80, "Control inventory changed")
        // SP03.5C2: frozen original lexical reason obligations; retain
        // the same observation IDs and count, strengthening the assertions.
        let requiredLexicalReasons: [String: String] = [
            "standalone-dollar/lax": "syntax: Unexpected character $ in \"{{ value $unknown }}\"",
            "standalone-dollar/strict": "syntax: Unexpected character $ in \"{{ value $unknown }}\"",
            "standalone-dollar/strict2": "syntax: Unexpected character $ in \"{{ value $unknown }}\"",
            "two-identifiers/lax": "syntax: Unexpected token: identifier(unused)",
            "filtered-tail/lax": "syntax: Unexpected token: identifier(unused)",
            "echo-no-suffix-authority/lax": "syntax: Unexpected token: identifier(unused)",
            "output-identifier/strict": "syntax: Unexpected token: identifier(unused)",
            "two-identifiers/strict": "syntax: Unexpected token: identifier(unused)",
            "filtered-tail/strict": "syntax: Unexpected token: identifier(unused)",
            "echo-no-suffix-authority/strict": "syntax: Unexpected token: identifier(unused)",
            "output-number/strict": "syntax: Unexpected token: number(1.0)",
            "output-quoted/strict": "syntax: Unexpected token: string(discarded | never)",
            "double-equals/lax": "syntax: Unexpected token: ==",
            "output-equals/strict": "syntax: Unexpected token: ==",
            "double-equals/strict": "syntax: Unexpected token: ==",
            "output-equals/strict2": "syntax: Unexpected token: ==",
            "output-number/strict2": "syntax: Expected end_of_string but found number",
            "output-less/strict2": "syntax: Expected end_of_string but found comparison",
            "output-greater/strict2": "syntax: Expected end_of_string but found comparison",
            "double-equals/strict2": "syntax: Expected end_of_string but found comparison",
            "comparison/strict2": "syntax: Expected end_of_string but found comparison",
            "output-dash/strict2": "syntax: Expected end_of_string but found dash",
            "output-lookup-dash/strict2": "syntax: Expected end_of_string but found dash",
            "no-base/lax": "syntax: Unexpected character ! in \"{{ ! }}\"",
            "no-base/strict": "syntax: Unexpected character ! in \"{{ ! }}\"",
            "no-base/strict2": "syntax: Unexpected character ! in \"{{ ! }}\"",
            "echo-no-punctuation-authority/lax": "syntax: Unexpected character ! in \"{{value ! }}\"",
            "echo-no-punctuation-authority/strict": "syntax: Unexpected character ! in \"{{value ! }}\"",
            "echo-no-punctuation-authority/strict2": "syntax: Unexpected character ! in \"{{value ! }}\"",
            "output-exclamation/strict": "syntax: Unexpected character ! in \"{{ value ! }}\"",
            "output-exclamation/strict2": "syntax: Unexpected character ! in \"{{ value ! }}\"",
            "comparison/lax": "syntax: Unexpected character < in \"{{ value <= }}\"",
            "comparison/strict": "syntax: Unexpected character < in \"{{ value <= }}\"",
            "output-less/strict": "syntax: Unexpected character < in \"{{ value < }}\"",
            "output-greater/strict": "syntax: Unexpected character > in \"{{ value > }}\"",
            "output-dash/strict": "syntax: Unexpected character - in \"{{ value - }}\"",
            "output-lookup-dash/strict": "syntax: Unexpected character - in \"{{ obj.name - }}\""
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
            "scope": "SP03.5B2B bounded output echo and numeric capture only",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
