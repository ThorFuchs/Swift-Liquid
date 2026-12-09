// SPDX-License-Identifier: Apache-2.0
// D3A: measured filter-name candidate; existing registration/parser routes unchanged.
import Foundation

private struct FilterNameControlFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw FilterNameControlFailure(description: why) }
}

// Freeze the actual old registration token guard, not a second approximation.
private func legacyIdentifier(_ name: String) -> Bool {
    guard let tokens = try? Lexer("{{ '' | \(name) }}").tokenize(), tokens.count == 5,
          tokens[0].type == .variableStart, tokens[2].type == .filter,
          tokens[4].type == .variableEnd,
          case .identifier(let parsed) = tokens[3].type else { return false }
    return parsed.string.utf8.elementsEqual(name.utf8)
}

private func registered(_ name: String) throws -> Bool {
    do {
        let filters = try LiquidFilter.validated([LiquidFilter(name) { value, _, _ in value }])
        try require(filters.count == 1 && filters[ScalarKey(name)] != nil,
                    "Registration lost exact identity")
        return true
    } catch LiquidError.invalidValue { return false }
}

private struct Observation: Codable {
    let outcome: String
    let filterNames: [String]
    let reason: String?
}

private func observe(_ operation: () throws -> LiquidTemplate) throws -> Observation {
    do {
        let template = try operation()
        let names = try LiquidEngine().inspect(template).filterNames
        return Observation(outcome: "admitted", filterNames: names, reason: nil)
    } catch LiquidError.syntax(let message, let line, let column) {
        return Observation(outcome: "syntax", filterNames: [],
                           reason: "\(message) [\(line.map(String.init) ?? "nil"),\(column.map(String.init) ?? "nil")]")
    } catch SPFailure.unsupported(let reason, _) {
        return Observation(outcome: "experimentalUnsupported", filterNames: [], reason: reason)
    } catch SPFailure.syntax(let reason, _) {
        return Observation(outcome: "experimentalFramingSyntax", filterNames: [], reason: reason)
    }
    // Cancellation, limit exhaustion, invalid ownership and unexpected
    // errors propagate. None is a grammar comparison result.
}

private struct AdmissionRow: Codable {
    let id: Int
    let name: String
    let utf8: [UInt8]
    let legacyIdentifier: Bool
    let candidateIdentifier: Bool
    let legacyRegistration: Bool
    let candidateRegistration: Bool
    let prefixBytes: Int?
    let reservedKeyword: String?
}

private struct RouteRow: Codable {
    let nameID: Int
    let route: String
    let mode: String
    let profile: String
    let legacy: Observation
    let native: Observation
    let classification: String
}

@main struct FilterNameAdmissionControls {
    static func main() async throws {
        // Explicit Unicode, predicate, keyword, case and hostile-suffix witnesses.
        let base = [
            "", "_", "x", "X", "host_echo", "a0", "_0", "é", "e\u{301}", "漢字",
            "😀", "\u{301}", "a😀", "😀a", "a-β", "é-😀", "a_b-c", "a?", "blank?",
            "a-b?", "a?-b", "a??", "a-", "a--b", "a-0", "a-9b", "-a", "-", "0",
            "0name", "a  ", " a", "a\tb", "a\nb", "a\r\nb", "a\u{0}b", "a\u{A0}b",
            "a\u{200D}b", "a.b", "a:b", "a|b", "a$b", "a$", "$a", "a!", "a<",
            "a>", "a}}", "a-%}", "a'foo'", "a\"foo\"", "a/b", "a\\b", "a#b",
            "true", "false", "nil", "null", "blank", "raw", "doc", "enddoc",
            "ifchanged", "endifchanged", "macro", "call", "input", "pipeline", "import",
            "from", "slot", "fill", "block", "extends", "render_block", "debug",
            "recursive", "loop", "endpipeline", "If", "RAW", "IF", "for?",
            "if", "in", "is", "or", "and", "for", "case", "echo", "else", "when",
            "with", "break", "cycle", "elsif", "elseif", "else_if", "empty", "endif",
            "assign", "endfor", "endraw", "liquid", "render", "unless", "capture",
            "comment", "endcase", "include", "contains", "continue", "endblock",
            "endmacro", "tablerow", "decrement", "endliquid", "endunless", "increment",
            "endcapture", "endcomment", "endtablerow"
        ]
        let prefixes = ["a", "_", "é", "😀", "if", "raw", "0"]
        let suffixes = ["a", "0", "-", "-a", "-0", "-é", "--a", "?", "??", "_", "$"]
        var seen = Set<ScalarKey>()
        var names: [String] = []
        for name in base + standardFilterNames.sorted() +
            prefixes.flatMap({ prefix in suffixes.map { prefix + $0 } }) {
            if seen.insert(ScalarKey(name)).inserted { names.append(name) }
        }

        var admissions: [AdmissionRow] = []
        var routes: [RouteRow] = []
        var counts: [String: Int] = [:]
        var mismatches = 0
        for (index, name) in names.enumerated() {
            let prefix = try SOFilterNameGrammar.scan(name.utf8, charge: {})
            let exact = try SOFilterNameGrammar.admitsCompleteName(name)
            let previous = legacyIdentifier(name)
            let actualRegistration = try registered(name)
            let candidateRegistration = exact && !standardFilterNames.contains(name)
            if exact != previous || candidateRegistration != actualRegistration { mismatches += 1 }
            admissions.append(AdmissionRow(id: index, name: name, utf8: Array(name.utf8),
                legacyIdentifier: previous, candidateIdentifier: exact,
                legacyRegistration: actualRegistration, candidateRegistration: candidateRegistration,
                prefixBytes: prefix?.byteCount, reservedKeyword: prefix?.reservedKeyword))

            // Whole shape-valid names include reserved keywords: measure native
            // over-admission and under-admission without treating either as parity.
            // Malformed suffixes are still measured at registration above; they
            // are not authorized as executable source by this characterization.
            guard let prefix, prefix.byteCount == name.utf8.count else { continue }
            let sources = [
                ("output", "{{ '' | \(name) }}"),
                ("assign", "{% assign x = '' | \(name) %}{{ x }}"),
                ("echo", "{% echo '' | \(name) %}")
            ]
            for (route, source) in sources {
                for (mode, modeName) in [(LiquidSyntaxMode.lax, "lax"), (.strict, "strict"), (.strict2, "strict2")] {
                    for (profile, profileName) in [(LiquidExtensionProfile.standard, "standard"), (.closedSystemV1, "closedSystemV1")] {
                        let old = try observe {
                            try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile)
                        }
                        let new = try observe {
                            let invocation = try SONativeInvocation(text: source, name: "filter-name-control", limits: .default)
                            return try invocation.finish(mode: mode, extensionProfile: profile).template
                        }
                        func exactName(_ value: Observation) -> Bool {
                            value.filterNames.count == 1 &&
                                value.filterNames[0].utf8.elementsEqual(name.utf8)
                        }
                        let classification: String
                        if old.outcome == "admitted" && new.outcome == "admitted" {
                            classification = exactName(old) && exactName(new) ? "bothAcceptedExact" : "acceptedNonExact"
                        } else if old.outcome == "admitted" {
                            classification = "legacyOnly"
                        } else if new.outcome == "admitted" {
                            classification = "nativeOnly"
                        } else if old.outcome == new.outcome && old.reason == new.reason {
                            classification = "bothRejectedExact"
                        } else {
                            classification = "bothRejectedDifferent"
                        }
                        counts[classification, default: 0] += 1
                        routes.append(RouteRow(nameID: index, route: route, mode: modeName,
                            profile: profileName, legacy: old, native: new, classification: classification))
                    }
                }
            }
        }

        // Check the candidate as a bounded prefix scanner over a non-zero
        // original slice. It must not consume following payload syntax.
        let owned = Array("xxa-β?:tail".utf8)
        let slice = owned[2...]
        let ownedPrefix = try SOFilterNameGrammar.scan(slice, charge: {})
        try require(ownedPrefix?.byteCount == "a-β?".utf8.count && ownedPrefix?.reservedKeyword == nil,
                    "Owned prefix consumed neighboring syntax")
        let long = String(repeating: "a-b", count: 4096) + "?"
        var measured = SPBudget(bytes: long.utf8.count, ceiling: nil, checkpoint: nil)
        let complete = try SOFilterNameGrammar.scan(long.utf8, charge: { try measured.step(.expression) })
        try require(complete?.byteCount == long.utf8.count, "Long name lost bytes")
        let work = measured.work.reduce(0, +)
        var exact = SPBudget(bytes: long.utf8.count, ceiling: work, checkpoint: nil)
        _ = try SOFilterNameGrammar.scan(long.utf8, charge: { try exact.step(.expression) })
        try require(exact.work == measured.work, "Exact name work differs")
        var short = SPBudget(bytes: long.utf8.count, ceiling: work - 1, checkpoint: nil)
        do {
            _ = try SOFilterNameGrammar.scan(long.utf8, charge: { try short.step(.expression) })
            throw FilterNameControlFailure(description: "Name scan escaped insufficient work")
        } catch LiquidError.limitExceeded("parseWork") { }

        let cancelled = Task { () -> Bool in
            var budget = SPBudget(bytes: long.utf8.count, ceiling: nil, checkpoint: { phase, count in
                if phase == .expression && count >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
            })
            do {
                _ = try SOFilterNameGrammar.scan(long.utf8, charge: { try budget.step(.expression) })
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        let terminal = await cancelled.value
        try require(terminal, "Name scanner swallowed cancellation")

        let encoder = JSONEncoder()
        let admissionData = try encoder.encode(admissions)
        let routeData = try encoder.encode(routes)
        let report: [String: Any] = [
            "scope": "SP03.5D3A filter-name characterization, no caller cutover",
            "uniqueNames": names.count,
            "registrationMismatches": mismatches,
            "routeObservations": routes.count,
            "routeClasses": counts,
            "scannerControls": 4,
            "longNameWork": work,
            "admissions": try JSONSerialization.jsonObject(with: admissionData),
            "routes": try JSONSerialization.jsonObject(with: routeData)
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        try require(mismatches == 0, "Registration candidate differs from the retained oracle")
    }
}
