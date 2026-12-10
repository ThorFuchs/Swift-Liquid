// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5B3C1 controls: owned output filter lexical junk.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct FilterLexicalFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw FilterLexicalFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, profile: LiquidExtensionProfile = .standard,
                    ceiling: Int? = nil, checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: .default,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode, extensionProfile: profile)
}
private func rejected(_ operation: () throws -> Void, experimental: Bool = false) throws -> String {
    do {
        try operation()
        throw FilterLexicalFailure(description: "Rejected input published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return "syntax: " + message
    } catch SPFailure.unsupported(let reason, _) where experimental {
        return "experimental unsupported: " + reason
    } catch SPFailure.syntax(let reason, _) where experimental {
        return "experimental framing syntax: " + reason
    }
}
private func outputExpression(_ template: LiquidTemplate) throws -> LiquidExpression {
    guard case .template(let nodes) = template.ast, nodes.count == 1,
          case .output(let expression, _) = nodes[0] else {
        throw FilterLexicalFailure(description: "Output AST shape")
    }
    return expression
}
private struct Vector {
    let id: String
    let source: String
    let output: String
    let reason: String?
    let fragment: String?
    init(_ id: String, _ source: String, _ output: String,
         reason: String? = nil, fragment: String? = nil) {
        self.id = id
        self.source = source
        self.output = output
        self.reason = reason
        self.fragment = fragment
    }
}

@main struct FilterLexicalControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let context: LiquidObject = ["obj": ["$key": "V"], "hidden": ["v": "NOT READ"]]
        let dollar = "Ignored lax filter name dollar junk"
        let quote = "Ignored paired lax filter quote fragment"
        let terminalQuote = "Ignored terminal lax filter stray quote"
        let permissive: [Vector] = [
            .init("dollar-split-reference", "{{ 'hi there' | split$$$: ' ' | first }}", "hi",
                  reason: dollar, fragment: "$$$"),
            .init("dollar-pipe", "{{ 'hi' | upcase$$ | append: '!' }}", "HI!",
                  reason: dollar, fragment: "$$"),
            .init("dollar-separated", "{{ 'hi' | append $$$: '!' }}", "hi!",
                  reason: dollar, fragment: "$$$"),
            .init("paired-quote-reference", "{{ 'abc' | append:\"x\"\" | z\" | append: \"q\" }}", "abcxq",
                  reason: quote, fragment: "\" | z\""),
            .init("paired-quote-at-end", "{{ 'abc' | append:\"x\"\" | z\" }}", "abcx",
                  reason: quote, fragment: "\" | z\""),
            .init("paired-quote-inert-pipes", "{{ 'abc' | append:\"x\"\" | hidden.v | ignored\" | append: \"q\" }}", "abcxq",
                  reason: quote, fragment: "\" | hidden.v | ignored\"")
        ]
        let ordinary: [Vector] = [
            .init("quoted-dollar", "{{ '$' | append: '$' }}", "$$"),
            .init("ordinary-split", "{{ 'hi there' | split:' ' | first }}", "hi"),
            .init("ordinary-dollar-key", "{{ obj['$key'] | append: '!' }}", "V!"),
            .init("ordinary-quoted-pipe", "{{ 'x' | append: '|' | append: '!' }}", "x|!"),
            .init("ordinary-quoted-output-close", "{{ 'x' | append: '}}' }}", "x}}")
        ]
        let refusals: [(String, String)] = [
            ("dollar-before-name", "{{ 'x' | $append: '!' }}"),
            ("dollar-followed-by-word", "{{ 'x' | append$bad: '!' }}"),
            ("dollar-followed-by-dot", "{{ 'x' | append$$.bad: '!' }}"),
            ("dollar-as-operand", "{{ 'x' | append: $unknown }}"),
            ("assignment-no-dollar-junk", "{% assign x = 'x' | append$$: '!' %}{{ x }}"),
            ("echo-no-dollar-junk", "{% echo 'x' | append$$: '!' %}"),
            ("unclosed-ordinary-literal", "{{ 'x' | append: 'unterminated }}"),
            ("stray-quote-no-filter", "{{ 'x'\" }}"),
            ("stray-quote-numeric-argument", "{{ 'x' | append: 1\" }}"),
            ("stray-quote-trim-close", "{{ 'x' | append: 'y'\" -}}")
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
            for sample in permissive + ordinary {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .lax || sample.reason == nil {
                        let before = try historicalTemplate(sample.source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(sample.source, mode: mode)
                        stage = "AST and inspection"
                        try require(try outputExpression(before) == outputExpression(after.template), "Filter AST differs")
                        try require(try engine.inspect(before) == engine.inspect(after.template), "Inspection differs")
                        try require(after.template.source.utf8.elementsEqual(sample.source.utf8) &&
                                    after.template.syntaxMode == mode, "Source or mode changed")
                        if let reason = sample.reason {
                            try require(after.recoveries.count == 1, "Missing or duplicated recovery witness")
                            let witness = after.recoveries[0]
                            let bytes = Array(sample.source.utf8)
                            try require(witness.span.range.lowerBound >= 0 &&
                                        witness.span.range.upperBound <= bytes.count, "Recovery outside source")
                            let fragment = String(decoding: bytes[witness.span.range], as: UTF8.self)
                            try require(witness.diagnostic == reason && fragment == sample.fragment,
                                        "Recovery reason or exact fragment differs")
                        } else {
                            try require(after.recoveries.isEmpty, "Unexpected recovery")
                        }
                        if sample.id == "paired-quote-inert-pipes" {
                            let inspection = try engine.inspect(after.template)
                            try require(!inspection.variableRoots.contains("hidden") &&
                                        !inspection.filterNames.contains("ignored"), "Inert fragment gained authority")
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

        // Successor dispositions: preserve the predecessor IDs and source
        // bytes. Three prior experimental scope refusals now require actual
        // legacy/native parity, with strict/strict2 neighbors.
        let lexicalCombinations: [(String, String, String, [String], [String])] = [
            ("terminal-dollar-scope", "{{ 'x' | upcase$$ }}", "X", [dollar], ["$$"]),
            ("quote-trailing-junk-scope", "{{ 'abc' | append:\"x\"\" | z\"junk | append: \"q\" }}", "abcxq",
             [quote], ["\" | z\"junk"]),
            ("combined-recovery-scope", "{{ 'x' | append$$:\"q\"\" | z\" }}", "xq",
             [dollar, quote], ["$$", "\" | z\""]),
            ("repeated-filter-dollar", "{{ 'x' | upcase$$ | append$$$: '!' }}", "X!",
             [dollar, dollar], ["$$", "$$$"]),
            ("combined-terminal-dollar", "{{ 'x' | append$:\"q\"\" | z\" | upcase$ }}", "XQ",
             [dollar, quote, dollar], ["$", "\" | z\"", "$"]),
            ("unmatched-quote-frame-scope", "{{ 'abc' | append:'x'\" }}", "abcx",
             [terminalQuote], ["\""]),
            ("quote-trailing-dollar-scope", "{{ 'abc' | append:\"x\"\" | z\"$junk | append: \"q\" }}", "abcxq",
             [quote], ["\" | z\"$junk"]),
            ("stray-quote-same-delimiter", "{{ 'abc' | append:\"x\"\" }}", "abcx",
             [terminalQuote], ["\""]),
            ("stray-quote-with-dollar", "{{ 'abc' | append$:'x'\" }}", "abcx",
             [dollar, terminalQuote], ["$", "\""]),
            ("stray-quote-whitespace", "{{ 'abc' | append:'x' \n \" }}", "abcx",
             [terminalQuote], ["\""])
        ]
        for mode in modes {
            for (id, source, expected, reasons, fragments) in lexicalCombinations {
                var stage = "legacy parse"
                var legacyReason: String?
                var nativeReason: String?
                do {
                    if mode == .lax {
                        let before = try historicalTemplate(source, syntaxMode: mode)
                        stage = "native parse"
                        let after = try native(source, mode: mode)
                        stage = "AST and ordered witnesses"
                        try require(try outputExpression(before) == outputExpression(after.template), "Filter AST differs")
                        try require(try engine.inspect(before) == engine.inspect(after.template), "Inspection differs")
                        try require(after.template.source.utf8.elementsEqual(source.utf8) &&
                                    after.template.syntaxMode == mode &&
                                    after.recoveries.map(\.diagnostic) == reasons, "Source, mode or reasons differ")
                        let bytes = Array(source.utf8)
                        var previousEnd = 0
                        var actual: [String] = []
                        for witness in after.recoveries {
                            let range = witness.span.range
                            try require(range.lowerBound >= previousEnd && range.upperBound <= bytes.count &&
                                        !range.isEmpty, "Recovery spans overlap or escape")
                            actual.append(String(decoding: bytes[range], as: UTF8.self))
                            previousEnd = range.upperBound
                        }
                        try require(actual == fragments, "Recovery fragments differ")
                        stage = "render"
                        let a = try await engine.renderWithDiagnostics(before, context: context)
                        let b = try await engine.renderWithDiagnostics(after.template, context: context)
                        let c = try await engine.render(after.template, context: context)
                        try require(a.output == expected && b.output == a.output && c == a.output &&
                                    a.diagnostics.isEmpty && b.diagnostics.isEmpty, "Output or diagnostics changed")
                        let m1 = try await engine.renderWithMetrics(before, context: context)
                        let m2 = try await engine.renderWithMetrics(after.template, context: context)
                        try require(m1.metrics.renderSteps == m2.metrics.renderSteps && m1.output == m2.output,
                                    "Render work differs")
                    } else {
                        legacyReason = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                        stage = "native rejection"
                        nativeReason = try rejected({ _ = try native(source, mode: mode) }, experimental: true)
                    }
                    report(id, mode, "passed", legacyReason: legacyReason, nativeReason: nativeReason)
                } catch {
                    report(id, mode, "failed", error: "\(stage): \(error)",
                           legacyReason: legacyReason, nativeReason: nativeReason)
                }
            }
            // A trim marker is not a plain output close. Its exact physical
            // boundary must not be inferred from the shortened payload.
            let source = "{{ 'x' | upcase$$ -}}"
            var legacyReason: String?
            var nativeReason: String?
            do {
                legacyReason = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                nativeReason = try rejected({ _ = try native(source, mode: mode) }, experimental: true)
                report("terminal-dollar-trim-rejected", mode, "passed",
                       legacyReason: legacyReason, nativeReason: nativeReason)
            } catch {
                report("terminal-dollar-trim-rejected", mode, "failed", error: String(describing: error),
                       legacyReason: legacyReason, nativeReason: nativeReason)
            }
        }
        // D1B-quote: retain both original scope identities and source
        // bytes. The parent target measured both lax acceptances and the
        // following exact strict-mode reasons in both profiles.
        let finalQuoteScopes: [(String, String, String, String?, String, String)] = [
            ("stray-quote-following-text-scope", "{{ 'abc' | append:'x'\" }}TAIL", "abcxTAIL", "TAIL",
             "Ignored terminal lax filter stray quote", "syntax: Unexpected character \" in \"{{ 'abc' | append:'x'\" }}\""),
            ("stray-quote-before-filter-scope", "{{ 'hi there' | split:'t'\" | reverse | first }}", "here", nil,
             "Ignored lax filter stray quote before filter", "syntax: Unexpected character \" in \"{{ 'hi there' | split:'t'\" | reverse | first }}\"")
        ]
        for (id, source, output, tail, reason, strict2Reason) in finalQuoteScopes {
            var evidence: [[String: Any]] = []
            do {
                let profiles: [(String, LiquidExtensionProfile)] = [("standard", .standard), ("closedSystemV1", .closedSystemV1)]
                for (profileName, profile) in profiles {
                    let before = try historicalTemplate(source, syntaxMode: .lax, extensionProfile: profile)
                    let after = try native(source, mode: .lax, profile: profile)
                    func ownedExpression(_ template: LiquidTemplate) throws -> LiquidExpression {
                        guard case .template(let nodes) = template.ast,
                              nodes.count == (tail == nil ? 1 : 2),
                              case .output(let expression, _) = nodes[0] else {
                            throw FilterLexicalFailure(description: "D1B quote output shape")
                        }
                        if let tail {
                            guard case .text(let text) = nodes[1], text.string == tail else {
                                throw FilterLexicalFailure(description: "D1B quote literal tail changed")
                            }
                        }
                        return expression
                    }
                    try require(try ownedExpression(before) == ownedExpression(after.template), "D1B quote AST differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "D1B quote inspection differs")
                    try require(after.template.source.utf8.elementsEqual(source.utf8) &&
                                after.template.syntaxMode == .lax && after.template.extensionProfile == profile,
                                "D1B quote source or policy changed")
                    let bytes = Array(source.utf8)
                    try require(after.recoveries.count == 1, "D1B quote witness count")
                    let witness = after.recoveries[0]
                    let expectedOffset = bytes.firstIndex(of: 34)
                    try require(witness.diagnostic == reason && witness.span.range.count == 1 &&
                                witness.span.range.lowerBound == expectedOffset &&
                                witness.span.range.upperBound <= bytes.count &&
                                String(decoding: bytes[witness.span.range], as: UTF8.self) == "\"",
                                "D1B quote witness differs")
                    let tape = after.tape
                    let buffer = tape.sourceBuffer
                    try require(tape.partCount == (tail == nil ? 1 : 2), "D1B quote frame count")
                    let part = try tape.part(at: 0)
                    let owner = try tape.ownedPayload(frame: part.frame, source: buffer)
                    do {
                        _ = try tape.executablePayload(frame: part.frame, source: buffer)
                        throw FilterLexicalFailure(description: "Conditional output issued raw executable span")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        _ = try owner.child(owner.range, source: buffer)
                        throw FilterLexicalFailure(description: "Conditional output issued child")
                    } catch SPFailure.invalidOwnership { }
                    if tail != nil {
                        let textPart = try tape.part(at: 1)
                        try require(textPart.role == .text, "Following literal text became executable")
                        do {
                            _ = try tape.ownedPayload(frame: textPart.frame, source: buffer)
                            throw FilterLexicalFailure(description: "Following text issued executable owner")
                        } catch SPFailure.invalidOwnership { }
                    }
                    let a = try await engine.renderWithDiagnostics(before, context: context)
                    let b = try await engine.renderWithDiagnostics(after.template, context: context)
                    let c = try await engine.render(after.template, context: context)
                    try require(a.output == output && b.output == a.output && c == a.output &&
                                a.diagnostics.isEmpty && b.diagnostics.isEmpty, "D1B quote output/diagnostics differ")
                    let m1 = try await engine.renderWithMetrics(before, context: context)
                    let m2 = try await engine.renderWithMetrics(after.template, context: context)
                    try require(m1.metrics.renderSteps == m2.metrics.renderSteps && m1.output == m2.output,
                                "D1B quote render work differs")
                    let total = after.work.reduce(0, +)
                    let exact = try native(source, mode: .lax, profile: profile, ceiling: total)
                    try require(exact.work == after.work && exact.recoveries.count == 1, "D1B quote exact work differs")
                    do {
                        _ = try native(source, mode: .lax, profile: profile, ceiling: total - 1)
                        throw FilterLexicalFailure(description: "D1B quote insufficient budget published AST")
                    } catch LiquidError.limitExceeded("parseWork") { }
                    evidence.append(["mode": "lax", "profile": profileName, "legacyAdmission": "accepted",
                                     "nativeAdmission": "accepted", "output": a.output,
                                     "recovery": reason, "fragment": "\"", "work": total])
                    for mode: LiquidSyntaxMode in [.strict, .strict2] {
                        let required = mode == .strict ? "syntax: Unterminated string literal" : strict2Reason
                        let old = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        let new = try rejected { _ = try native(source, mode: mode, profile: profile) }
                        try require(old == required && new == required,
                                    "Frozen D1B quote reason mismatch: \(required) / \(old) / \(new)")
                        evidence.append(["mode": mode.rawValue, "profile": profileName, "legacyAdmission": "rejected",
                                         "nativeAdmission": "rejected", "requiredReason": required,
                                         "legacyReason": old, "nativeReason": new])
                    }
                }
                try require(evidence.count == 6, "D1B quote scope mode/profile coverage")
                report(id, .lax, "passed")
            } catch { report(id, .lax, "failed", error: String(describing: error)) }
            rows[rows.count - 1]["scopeEvidence"] = evidence
            rows[rows.count - 1]["historicalScope"] = "D1B_QUOTE_NATIVE_ONLY_TO_PARITY"
        }

        for (id, profile) in [("standard-filter-dollar-policy", LiquidExtensionProfile.standard),
                              ("closed-system-filter-dollar-policy", LiquidExtensionProfile.closedSystemV1)] {
            let source = "{{ 'hi' | append$$: '!' }}"
            do {
                let before = try historicalTemplate(source, syntaxMode: .lax, extensionProfile: profile)
                let after = try native(source, mode: .lax, profile: profile)
                try require(try outputExpression(before) == outputExpression(after.template), "Profile changed filter identity")
                try require(after.template.extensionProfile == profile && after.recoveries.count == 1 &&
                            after.recoveries[0].diagnostic == dollar, "Profile or lexical witness differs")
                let bad = "{{ 'hi' | append$$: article.$unknown }}"
                _ = try rejected { _ = try historicalTemplate(bad, syntaxMode: .lax, extensionProfile: profile) }
                _ = try rejected { _ = try native(bad, mode: .lax, profile: profile) }
                report(id, .lax, "passed")
            } catch { report(id, .lax, "failed", error: String(describing: error)) }
        }

        let long = "{{ 'x' | append" + String(repeating: "$", count: 8192) + ": '!' }}"
        do {
            let first = try native(long, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(long, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1, "Exact work boundary differs")
            try require(try await engine.render(exact.template) == "x!", "Inert dollar run changed output")
            do {
                _ = try native(long, mode: .lax, ceiling: total - 1)
                throw FilterLexicalFailure(description: "Insufficient budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("filter-lexical-work", .lax, "passed")
        } catch { report("filter-lexical-work", .lax, "failed", error: String(describing: error)) }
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
            try require(await task.value, "Cancellation during lexical junk scan was not terminal")
            let healthy = try native("{{ 'x' | append$$: '!' }}", mode: .lax)
            try require(try await engine.render(healthy.template) == "x!", "Healthy reuse failed")
            report("filter-lexical-cancellation", .lax, "passed")
        } catch { report("filter-lexical-cancellation", .lax, "failed", error: String(describing: error)) }

        // The candidate may issue a conditional complete-output owner, but
        // neither raw span nor child grammar authority may lose its witness.
        do {
            let source = "{{ 'abc' | append:'x'\" }}"
            let result = try native(source, mode: .lax)
            let tape = result.tape
            let buffer = tape.sourceBuffer
            let part = try tape.part(at: 0)
            let owner = try tape.ownedPayload(frame: part.frame, source: buffer)
            do {
                _ = try tape.executablePayload(frame: part.frame, source: buffer)
                throw FilterLexicalFailure(description: "Conditional owner issued unconditional span")
            } catch SPFailure.invalidOwnership { }
            do {
                _ = try owner.child(owner.range, source: buffer)
                throw FilterLexicalFailure(description: "Conditional owner issued child span")
            } catch SPFailure.invalidOwnership { }
            var budget = SPBudget(bytes: source.utf8.count, ceiling: nil, checkpoint: nil)
            do {
                _ = try SOExpressionReader(source: buffer, payload: owner, mode: .lax,
                                           depthLimit: 64, budget: budget)
                throw FilterLexicalFailure(description: "Conditional owner admitted as generic header")
            } catch SPFailure.invalidOwnership { }
            try budget.step(.validation)
            var reader = try SOExpressionReader(source: buffer, payload: owner, mode: .lax,
                                                depthLimit: 64, budget: budget, completeOutput: true)
            let offsetBefore = reader.headerOffset
            let workBefore = reader.budget.work
            var deniedEntries: [String] = []
            func denyHeader(_ name: String, _ operation: (inout SOExpressionReader) throws -> Void) throws {
                do {
                    try operation(&reader)
                    throw FilterLexicalFailure(description: "Complete output admitted header entry \(name)")
                } catch SPFailure.invalidOwnership {
                    try require(reader.headerOffset == offsetBefore && reader.budget.work == workBefore,
                                "Rejected header entry consumed source/work: \(name)")
                    deniedEntries.append(name)
                }
            }
            try denyHeader("headerPeek") { _ = try $0.headerPeek() }
            try denyHeader("headerConsume") { _ = try $0.headerConsume(39) }
            try denyHeader("headerConsumeWord") { _ = try $0.headerConsumeWord("append") }
            try denyHeader("headerAttributeName") { _ = try $0.headerAttributeName() }
            try denyHeader("headerUnexpected") { try $0.headerUnexpected() }
            try denyHeader("headerDiscardLexeme") { try $0.headerDiscardLexeme() }
            try denyHeader("headerDiscardRemainder") { try $0.headerDiscardRemainder() }
            try denyHeader("headerExpression") { _ = try $0.headerExpression() }
            try denyHeader("headerPartialReference") { _ = try $0.headerPartialReference() }
            try denyHeader("headerCaseOperand") { _ = try $0.headerCaseOperand() }
            try denyHeader("headerIdentifier") { _ = try $0.headerIdentifier() }
            try denyHeader("headerCaptureTarget") { _ = try $0.headerCaptureTarget() }
            try denyHeader("headerOperand") { _ = try $0.headerOperand() }
            try denyHeader("requireHeaderEnd") { try $0.requireHeaderEnd() }
            try denyHeader("discardCycleFragmentSuffix") { try $0.discardCycleFragmentSuffix() }
            try denyHeader("condition") { _ = try $0.condition() }
            try require(deniedEntries.count == 16 && Set(deniedEntries).count == 16,
                        "Conditional owner entry inventory differs")

            guard case .rejected(.invalidOwnership) = try reader.expression() else {
                throw FilterLexicalFailure(description: "Conditional owner admitted without output policy")
            }
            guard case .rejected(.invalidOwnership) = try reader.expression(allowEmpty: true, assignmentRHS: true) else {
                throw FilterLexicalFailure(description: "Conditional output acquired assignment policy")
            }
            try require(reader.headerOffset == offsetBefore && reader.budget.work == workBefore,
                        "Wrong expression entry consumed source/work")
            guard case .recovered(let expression, let witnesses) = try reader.expression(allowEmpty: true) else {
                throw FilterLexicalFailure(description: "Complete output no longer discharges conditional witness")
            }
            try require(try outputExpression(result.template) == expression &&
                        witnesses.count == 1 && witnesses[0].span.range == result.recoveries.first?.span.range &&
                        witnesses.map(\.diagnostic) == [terminalQuote],
                        "Conditional output changed after refused entry attempts")
            try require(result.recoveries.map(\.diagnostic) == [terminalQuote], "Conditional witness lost")

            // A plain or trim-marked native output can grant full output
            // authority, but an equal-range child cannot re-mint it.
            var ownerVariants = 0
            for ordinary in ["{{ 123abc | upcase }}", "{{- 123abc | upcase -}}"] {
                let plain = try native(ordinary, mode: .lax)
                let plainTape = plain.tape
                let plainBuffer = plainTape.sourceBuffer
                let plainPart = try plainTape.part(at: 0)
                let complete = try plainTape.ownedPayload(frame: plainPart.frame, source: plainBuffer)
                let child = try complete.child(complete.range, source: plainBuffer)
                let local = SPBudget(bytes: ordinary.utf8.count, ceiling: nil, checkpoint: nil)
                do {
                    _ = try SOExpressionReader(source: plainBuffer, payload: child, mode: .lax,
                                               depthLimit: 64, budget: local, completeOutput: true)
                    throw FilterLexicalFailure(description: "Child span minted output authority")
                } catch SPFailure.invalidOwnership { }
                do {
                    _ = try SOExpressionReader(source: plainBuffer, payload: complete, mode: .lax,
                                               depthLimit: 64, budget: local)
                    throw FilterLexicalFailure(description: "Native output entered generic reader")
                } catch SPFailure.invalidOwnership { }
                var header = try SOExpressionReader(source: plainBuffer, payload: child, mode: .lax,
                                                   depthLimit: 64, budget: local)
                let childOffset = header.headerOffset
                let childWork = header.budget.work
                guard case .rejected(.invalidOwnership) = try header.expression(allowEmpty: true) else {
                    throw FilterLexicalFailure(description: "Generic reader selected output policy")
                }
                try require(header.headerOffset == childOffset && header.budget.work == childWork,
                            "Rejected child policy consumed work")
                var output = try SOExpressionReader(source: plainBuffer, payload: complete, mode: .lax,
                                                   depthLimit: 64, budget: local, completeOutput: true)
                guard case .recovered(let value, let recovered) = try output.expression(allowEmpty: true) else {
                    throw FilterLexicalFailure(description: "Complete output grammar rejected")
                }
                try require(try outputExpression(plain.template) == value &&
                            recovered.map(\.diagnostic) == ["Interpreted digit-leading lax root"],
                            "Complete output grammar changed")
                ownerVariants += 1
            }
            try require(ownerVariants == 2, "Complete output owner variant inventory differs")
            // The original two later-frame refusal identities are retained:
            // a structurally indexed later owner must deny all executable
            // payload access before actual first-output discharge. Add the
            // same-delimiter neighbor without removing either prior case.
            var laterFrameRefusals = 0
            var dischargedLaterFrames = 0
            var foreignGrantRefusals = 0
            for ambiguous in [
                "{{ 'abc' | append:'x'\" }}{{ hidden.v }}",
                "{{ 'hi there' | split:'t'\" | reverse | first }}{% assign z = hidden.v %}",
                "{{ 'abc' | append:'x'\" }}{{ \"later\" }}"
            ] {
                let admitted = try SONativeSourceAdmission.admit(ambiguous, limit: LiquidLimits.default.sourceBytes)
                var local = SPBudget(bytes: admitted.byteCount, ceiling: nil, checkpoint: nil)
                let conditional = try SOFrameTape.nativeFraming(admission: admitted, name: "conditional-later-frame",
                                                                 limits: .default, budget: &local)
                let buffer = conditional.sourceBuffer
                let first = try conditional.part(at: 0)
                let later = try conditional.part(at: 1)
                try require(first.role == .output && (later.role == .output || later.role == .tag),
                            "Conditional frame identities")
                do {
                    _ = try conditional.ownedPayload(frame: later.frame, source: buffer)
                    throw FilterLexicalFailure(description: "Undischarged later frame issued payload")
                } catch SPFailure.invalidOwnership { laterFrameRefusals += 1 }
                do {
                    _ = try conditional.executablePayload(frame: later.frame, source: buffer)
                    throw FilterLexicalFailure(description: "Undischarged later frame issued raw span")
                } catch SPFailure.invalidOwnership { }
                let initial = try conditional.ownedPayload(frame: first.frame, source: buffer)
                var reader = try SOExpressionReader(source: buffer, payload: initial, mode: .lax,
                                                   depthLimit: 64, budget: local, completeOutput: true)
                guard case .recovered = try reader.expression(allowEmpty: true),
                      let grant = reader.conditionalGrant else {
                    throw FilterLexicalFailure(description: "Complete output did not issue actual discharge")
                }
                _ = try conditional.ownedPayload(frame: later.frame, source: buffer, conditionalGrant: grant)
                dischargedLaterFrames += 1
                var otherBudget = SPBudget(bytes: admitted.byteCount, ceiling: nil, checkpoint: nil)
                let other = try SOFrameTape.nativeFraming(admission: admitted, name: "foreign-conditional",
                                                          limits: .default, budget: &otherBudget)
                let foreign = try other.part(at: 1)
                do {
                    _ = try other.ownedPayload(frame: foreign.frame, source: other.sourceBuffer, conditionalGrant: grant)
                    throw FilterLexicalFailure(description: "Foreign tape accepted discharge")
                } catch SPFailure.invalidOwnership { foreignGrantRefusals += 1 }
                for mode in [LiquidSyntaxMode.strict, .strict2] {
                    var rejecting = try SOExpressionReader(source: buffer, payload: initial, mode: mode,
                        depthLimit: 64, budget: local, completeOutput: true, ownedLexicalDiagnostics: true)
                    do {
                        let outcome = try rejecting.expression(allowEmpty: true)
                        guard case .rejected = outcome else {
                            throw FilterLexicalFailure(description: "Strict conditional output admitted")
                        }
                    } catch is LexerError { }
                    try require(rejecting.conditionalGrant == nil, "Strict conditional output issued grant")
                }
            }
            try require(laterFrameRefusals == 3 && dischargedLaterFrames == 3 && foreignGrantRefusals == 3,
                        "Conditional later-frame grant inventory")
            // A non-recoverable unclosed literal yields rejection evidence,
            // not a frame tape. Even a lax finish must not publish an AST.
            let broken = "{{ 'x' | append: 'unfinished }}"
            let admission = try SONativeSourceAdmission.admit(broken, limit: LiquidLimits.default.sourceBytes)
            var brokenBudget = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
            do {
                _ = try SOFrameTape.nativeFraming(admission: admission, name: "rejected-quote",
                                                 limits: .default, budget: &brokenBudget)
                throw FilterLexicalFailure(description: "Unclosed literal published tape")
            } catch let error as SORejectedOutputQuote {
                let diagnostic = try error.publicDiagnostic(mode: .lax, budget: &brokenBudget)
                guard case LiquidError.syntax(let message, nil, nil) = diagnostic else {
                    throw FilterLexicalFailure(description: "Unclosed literal diagnostic type or location")
                }
                try require(message == "Unterminated string literal", "Wrong terminal quote reason")
            }
            report("stray-quote-owner-custody", .lax, "passed")
            rows[rows.count - 1]["entryAuthorityEvidence"] = [
                "deniedHeaderEntries": deniedEntries,
                "deniedExpressionPolicies": 2,
                "unchangedCursorAndWork": true,
                "conditionalWitnessDischarged": true,
                "ordinaryOutputVariants": ownerVariants,
                "deniedChildOrGenericOutputEntries": ownerVariants * 3,
                "undischargedLaterExecutableFrameRefusals": laterFrameRefusals,
                "dischargedLaterFrames": dischargedLaterFrames,
                "foreignConditionalGrantRefusals": foreignGrantRefusals
            ] as [String: Any]
        } catch { report("stray-quote-owner-custody", .lax, "failed", error: String(describing: error)) }

        let terminalSource = "{{ 'abc' | append:'x'\"" + String(repeating: " ", count: 8192) + "}}"
        do {
            let first = try native(terminalSource, mode: .lax)
            let total = first.work.reduce(0, +)
            let exact = try native(terminalSource, mode: .lax, ceiling: total)
            try require(exact.work == first.work && exact.recoveries.count == 1 &&
                        exact.recoveries[0].span.range.count == 1, "Terminal quote work/witness differs")
            try require(try await engine.render(exact.template) == "abcx", "Terminal quote changed output")
            do {
                _ = try native(terminalSource, mode: .lax, ceiling: total - 1)
                throw FilterLexicalFailure(description: "Insufficient terminal quote budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            let textTail = String(repeating: "T", count: 8192)
            let followed = "{{ 'abc' | append:'x'\" }}" + textTail
            let followedResult = try native(followed, mode: .lax)
            let followedWork = followedResult.work.reduce(0, +)
            let exactFollowed = try native(followed, mode: .lax, ceiling: followedWork)
            let followedOutput = try await engine.render(exactFollowed.template)
            try require(exactFollowed.work == followedResult.work &&
                        exactFollowed.recoveries.count == 1 &&
                        exactFollowed.tape.partCount == 2 &&
                        followedOutput == "abcx" + textTail,
                        "Conditional literal-tail work or output differs")
            do {
                _ = try native(followed, mode: .lax, ceiling: followedWork - 1)
                throw FilterLexicalFailure(description: "Insufficient literal-tail budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            // The diagnostic-only path must consume work too. Measure its
            // complete rejected invocation using the same two operations.
            let broken = "é\n{{ 'x' | append: '" + String(repeating: "a", count: 8192) + " }}"
            let admission = try SONativeSourceAdmission.admit(broken, limit: LiquidLimits.default.sourceBytes)
            var rejectedBudget = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
            let expected: String
            do {
                _ = try SOFrameTape.nativeFraming(admission: admission, name: "rejected-work",
                                                 limits: .default, budget: &rejectedBudget)
                throw FilterLexicalFailure(description: "Unclosed literal published tape")
            } catch let error as SORejectedOutputQuote {
                let diagnostic = try error.publicDiagnostic(mode: .strict2, budget: &rejectedBudget)
                expected = String(describing: diagnostic)
            }
            let rejectedTotal = rejectedBudget.work.reduce(0, +)
            do {
                _ = try native(broken, mode: .strict2, ceiling: rejectedTotal)
                throw FilterLexicalFailure(description: "Rejected input published AST")
            } catch let error as LiquidError {
                try require(String(describing: error) == expected, "Exact rejected work diagnostic differs")
            }
            do {
                _ = try native(broken, mode: .strict2, ceiling: rejectedTotal - 1)
                throw FilterLexicalFailure(description: "Insufficient diagnostic budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            report("stray-quote-work", .lax, "passed")
        } catch { report("stray-quote-work", .lax, "failed", error: String(describing: error)) }
        do {
            let task = Task { () -> Bool in
                do {
                    _ = try native(terminalSource, mode: .lax, checkpoint: { phase, work in
                        if phase == .framing && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await task.value, "Cancellation during terminal quote framing was not terminal")
            let followed = "{{ 'abc' | append:'x'\" }}" + String(repeating: "T", count: 8192)
            let tailTask = Task { () -> Bool in
                do {
                    _ = try native(followed, mode: .lax, checkpoint: { phase, work in
                        if phase == .framing && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await tailTask.value, "Cancellation during conditional tail proof was not terminal")
            let broken = "{{ 'x' | append: '" + String(repeating: "a", count: 8192) + " }}"
            let rejectedTask = Task { () -> Bool in
                do {
                    _ = try native(broken, mode: .strict2, checkpoint: { phase, work in
                        if phase == .validation && work >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                    return false
                } catch is CancellationError { return true }
                catch { return false }
            }
            try require(await rejectedTask.value, "Cancellation during rejected quote validation was not terminal")
            let healthy = try native("{{ 'abc' | append:'x'\" }}", mode: .lax)
            try require(try await engine.render(healthy.template) == "abcx", "Healthy reuse failed")
            report("stray-quote-cancellation", .lax, "passed")
        } catch { report("stray-quote-cancellation", .lax, "failed", error: String(describing: error)) }

        try require(rows.count == 105, "Control inventory changed")
        // SP03.5C2: frozen original lexical reason obligations; retain
        // the same observation IDs and count, strengthening the assertions.
        let requiredLexicalReasons: [String: String] = [
            "assignment-no-dollar-junk/lax": "syntax: Unexpected character $ in \"x = 'x' | append$$: '!'\"",
            "assignment-no-dollar-junk/strict": "syntax: Unexpected character $ in \"x = 'x' | append$$: '!'\"",
            "assignment-no-dollar-junk/strict2": "syntax: Unexpected character $ in \"x = 'x' | append$$: '!'\"",
            "combined-recovery-scope/strict": "syntax: Unexpected character $ in \"{{ 'x' | append$$:\"q\"\" | z\" }}\"",
            "combined-recovery-scope/strict2": "syntax: Unexpected character $ in \"{{ 'x' | append$$:\"q\"\" | z\" }}\"",
            "dollar-as-operand/lax": "syntax: Unexpected character $ in \"{{ 'x' | append: $unknown }}\"",
            "dollar-as-operand/strict": "syntax: Unexpected character $ in \"{{ 'x' | append: $unknown }}\"",
            "dollar-as-operand/strict2": "syntax: Unexpected character $ in \"{{ 'x' | append: $unknown }}\"",
            "dollar-before-name/lax": "syntax: Unexpected character $ in \"{{ 'x' | $append: '!' }}\"",
            "dollar-before-name/strict": "syntax: Unexpected character $ in \"{{ 'x' | $append: '!' }}\"",
            "dollar-before-name/strict2": "syntax: Unexpected character $ in \"{{ 'x' | $append: '!' }}\"",
            "dollar-followed-by-dot/lax": "syntax: Unexpected character $ in \"{{ 'x' | append$$.bad: '!' }}\"",
            "dollar-followed-by-dot/strict": "syntax: Unexpected character $ in \"{{ 'x' | append$$.bad: '!' }}\"",
            "dollar-followed-by-dot/strict2": "syntax: Unexpected character $ in \"{{ 'x' | append$$.bad: '!' }}\"",
            "dollar-followed-by-word/lax": "syntax: Unexpected character $ in \"{{ 'x' | append$bad: '!' }}\"",
            "dollar-followed-by-word/strict": "syntax: Unexpected character $ in \"{{ 'x' | append$bad: '!' }}\"",
            "dollar-followed-by-word/strict2": "syntax: Unexpected character $ in \"{{ 'x' | append$bad: '!' }}\"",
            "dollar-pipe/strict": "syntax: Unexpected character $ in \"{{ 'hi' | upcase$$ | append: '!' }}\"",
            "dollar-pipe/strict2": "syntax: Unexpected character $ in \"{{ 'hi' | upcase$$ | append: '!' }}\"",
            "dollar-separated/strict": "syntax: Unexpected character $ in \"{{ 'hi' | append $$$: '!' }}\"",
            "dollar-separated/strict2": "syntax: Unexpected character $ in \"{{ 'hi' | append $$$: '!' }}\"",
            "dollar-split-reference/strict": "syntax: Unexpected character $ in \"{{ 'hi there' | split$$$: ' ' | first }}\"",
            "dollar-split-reference/strict2": "syntax: Unexpected character $ in \"{{ 'hi there' | split$$$: ' ' | first }}\"",
            "echo-no-dollar-junk/lax": "syntax: Unexpected character $ in \"{{'x' | append$$: '!' }}\"",
            "echo-no-dollar-junk/strict": "syntax: Unexpected character $ in \"{{'x' | append$$: '!' }}\"",
            "echo-no-dollar-junk/strict2": "syntax: Unexpected character $ in \"{{'x' | append$$: '!' }}\"",
            "repeated-filter-dollar/strict": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ | append$$$: '!' }}\"",
            "repeated-filter-dollar/strict2": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ | append$$$: '!' }}\"",
            "terminal-dollar-scope/strict": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ }}\"",
            "terminal-dollar-scope/strict2": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ }}\"",
            "terminal-dollar-trim-rejected/lax": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ }}\"",
            "terminal-dollar-trim-rejected/strict": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ }}\"",
            "terminal-dollar-trim-rejected/strict2": "syntax: Unexpected character $ in \"{{ 'x' | upcase$$ }}\"",
            "paired-quote-reference/strict": "syntax: Unexpected token: string( | z)",
            "paired-quote-at-end/strict": "syntax: Unexpected token: string( | z)",
            "quote-trailing-junk-scope/strict": "syntax: Unexpected token: string( | z)",
            "paired-quote-inert-pipes/strict": "syntax: Unexpected token: string( | hidden.v | ignored)",
            "unclosed-ordinary-literal/lax": "syntax: Unterminated string literal",
            "unclosed-ordinary-literal/strict": "syntax: Unterminated string literal",
            "stray-quote-numeric-argument/lax": "syntax: Unterminated string literal",
            "stray-quote-numeric-argument/strict": "syntax: Unterminated string literal",
            "stray-quote-trim-close/lax": "syntax: Unterminated string literal",
            "stray-quote-trim-close/strict": "syntax: Unterminated string literal",
            "stray-quote-no-filter/lax": "syntax: Unterminated string literal",
            "stray-quote-no-filter/strict": "syntax: Unterminated string literal",
            "unmatched-quote-frame-scope/strict": "syntax: Unterminated string literal",
            "stray-quote-same-delimiter/strict": "syntax: Unterminated string literal",
            "stray-quote-whitespace/strict": "syntax: Unterminated string literal",
            "unclosed-ordinary-literal/strict2": "syntax: Unexpected character ' in \"{{ 'x' | append: 'unterminated }}\"",
            "stray-quote-no-filter/strict2": "syntax: Unexpected character \" in \"{{ 'x'\" }}\"",
            "stray-quote-numeric-argument/strict2": "syntax: Unexpected character \" in \"{{ 'x' | append: 1\" }}\"",
            "stray-quote-trim-close/strict2": "syntax: Unexpected character \" in \"{{ 'x' | append: 'y'\" }}\"",
            "unmatched-quote-frame-scope/strict2": "syntax: Unexpected character \" in \"{{ 'abc' | append:'x'\" }}\"",
            "stray-quote-same-delimiter/strict2": "syntax: Unexpected character \" in \"{{ 'abc' | append:\"x\"\" }}\"",
            "stray-quote-whitespace/strict2": "syntax: Unexpected character \" in \"{{ 'abc' | append:'x' \n \" }}\"",
            "combined-terminal-dollar/strict": "syntax: Unexpected character $ in \"{{ 'x' | append$:\"q\"\" | z\" | upcase$ }}\"",
            "combined-terminal-dollar/strict2": "syntax: Unexpected character $ in \"{{ 'x' | append$:\"q\"\" | z\" | upcase$ }}\"",
            "quote-trailing-dollar-scope/strict": "syntax: Unexpected character $ in \"{{ 'abc' | append:\"x\"\" | z\"$junk | append: \"q\" }}\"",
            "quote-trailing-dollar-scope/strict2": "syntax: Unexpected character $ in \"{{ 'abc' | append:\"x\"\" | z\"$junk | append: \"q\" }}\"",
            "stray-quote-with-dollar/strict": "syntax: Unexpected character $ in \"{{ 'abc' | append$:'x'\" }}\"",
            "stray-quote-with-dollar/strict2": "syntax: Unexpected character $ in \"{{ 'abc' | append$:'x'\" }}\""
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
            "scope": "SP03.5B3C3 conditional terminal quote ownership successor",
            "rows": rows, "total": rows.count, "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
