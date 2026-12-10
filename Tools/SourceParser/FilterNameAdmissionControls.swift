// SPDX-License-Identifier: Apache-2.0
// D3B: shared filter-name admission and native routing; legacy document parser is the retained oracle.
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
        var unexpectedRouteMismatches = 0
        var knownDocRows = 0
        var predicateRows = 0
        var reservedRows = 0
        for (index, name) in names.enumerated() {
            let prefix = SOFilterNameGrammar.scan(name.utf8, charge: {})
            let exact = SOFilterNameGrammar.admitsCompleteName(name)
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
                            try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile)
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
                        // Freeze the D3A population and public observations,
                        // not merely its aggregate classification counts.
                        // The terminal doc-token legacy owner defect is a
                        // reviewed bounded correction supported by the W1.2A
                        // pinned reference and native ownership witnesses.
                        // Preserve the actual differing legacy observation.
                        let expected: Bool
                        if let keyword = prefix.reservedKeyword {
                            reservedRows += 1
                            let column = route == "output" ? 9 : route == "assign" ? 20 : 14
                            let reason = "Unexpected token: \(keyword) [1,\(column)]"
                            expected = classification == "bothRejectedExact" &&
                                old.outcome == "syntax" && old.reason == reason &&
                                old.filterNames.isEmpty && new.filterNames.isEmpty
                        } else if name == "doc", route != "output" {
                            knownDocRows += 1
                            let reason = mode == .strict2
                                ? "'doc' tag was never closed [1,1]"
                                : "Unclosed delimiter 'doc' [nil,nil]"
                            expected = classification == "nativeOnly" &&
                                old.outcome == "syntax" && old.reason == reason &&
                                old.filterNames.isEmpty && exactName(new)
                        } else {
                            if name.utf8.last == 63 { predicateRows += 1 }
                            expected = classification == "bothAcceptedExact"
                        }
                        if !expected { unexpectedRouteMismatches += 1 }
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
        let ownedPrefix = SOFilterNameGrammar.scan(slice, charge: {})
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

        // Full malformed-name registration coverage is in admissions.
        // Also verify that the source reader cannot consume an illegal
        // hyphen continuation or a second predicate suffix as a filter name.
        // W1.2: require the frozen original public diagnostic for every neighbor.
        let malformed = ["a-0", "a--b", "a-", "a??", "a?-b", "if-0"]
        var neighborRows: [RouteRow] = []
        var neighborContractMismatches = 0
        for name in malformed {
            guard let item = names.firstIndex(where: { $0.utf8.elementsEqual(name.utf8) }) else {
                throw FilterNameControlFailure(description: "Missing malformed name")
            }
            try require(!SOFilterNameGrammar.admitsCompleteName(name), "Malformed name admitted")
            for (mode, modeName) in [(LiquidSyntaxMode.lax, "lax"), (.strict, "strict"), (.strict2, "strict2")] {
                let source = "{{ '' | \(name) }}"
                let old = try observe { try historicalTemplate(source, syntaxMode: mode) }
                let new = try observe {
                    let invocation = try SONativeInvocation(text: source, name: "filter-neighbor", limits: .default)
                    return try invocation.finish(mode: mode).template
                }
                try require(!new.filterNames.contains(where: { $0.utf8.elementsEqual(name.utf8) }),
                            "Malformed complete spelling acquired filter authority")
                let classification: String
                if old.outcome == new.outcome && old.reason == new.reason &&
                    old.filterNames.map({ Array($0.utf8) }) == new.filterNames.map({ Array($0.utf8) }) {
                    classification = "exact"
                } else { classification = "neighborDifference" }
                // Exact reasons frozen from the D3B W12Evidence audit.
                let expected: String
                switch name {
                case "if-0":
                    expected = "Unexpected token: if [1,9]"
                case "a??" where mode == .strict2:
                    expected = "Expected end_of_string but found question [1,11]"
                case "a??":
                    expected = "Unexpected character ? in \"\(source)\" [1,1]"
                case "a-0":
                    expected = "Unexpected character - in \"\(source)\" [1,1]"
                default:
                    if mode == .strict2 {
                        let column = name == "a?-b" ? 11 : 10
                        expected = "Expected end_of_string but found dash [1,\(column)]"
                    } else {
                        expected = "Unexpected character - in \"\(source)\" [1,1]"
                    }
                }
                if classification != "exact" || old.outcome != "syntax" ||
                    new.outcome != "syntax" || old.reason != expected ||
                    new.reason != expected || !old.filterNames.isEmpty ||
                    !new.filterNames.isEmpty {
                    neighborContractMismatches += 1
                }
                neighborRows.append(RouteRow(nameID: item, route: "output", mode: modeName,
                    profile: "standard", legacy: old, native: new, classification: classification))
            }
        }

        // Prove actual dispatch, not just AST inspection, for the nine
        // previously missing predicate names in all three modes/routes.
        var predicateRenders = 0
        for name in names where SOFilterNameGrammar.admitsCompleteName(name) && name.utf8.last == 63 {
            let engine = try LiquidEngine(filters: [LiquidFilter(name) { _, _, _ in "called" }],
                                          strictFilters: true)
            for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
                for source in ["{{ '' | \(name) }}", "{% assign x = '' | \(name) %}{{ x }}", "{% echo '' | \(name) %}"] {
                    let old = try historicalTemplate(source, syntaxMode: mode)
                    let invocation = try SONativeInvocation(text: source, name: "filter-dispatch", limits: .default)
                    let new = try invocation.finish(mode: mode).template
                    let oldOutput = try await engine.render(old)
                    let newOutput = try await engine.render(new)
                    try require(oldOutput == "called" && newOutput == oldOutput,
                                "Predicate callback dispatch differs for \(name)")
                    predicateRenders += 1
                }
            }
        }

        // Header-expression callers share the same rule, while existing
        // strict2 header permissions remain unchanged.
        var headerRows = 0
        let headerSources = [
            ("{% case 'x' | a? %}{% when 'X' %}A{% endcase %}", false),
            ("{% case 'X' %}{% when 'x' | a? %}A{% endcase %}", false),
            ("{% for i in items | a? limit:2 %}{{ i }}{% endfor %}", false),
            ("{% include 'p' for items | a? as item %}", true)
        ]
        for (source, strict2Allowed) in headerSources {
            for mode in [LiquidSyntaxMode.lax, .strict, .strict2] where mode != .strict2 || strict2Allowed {
                for profile in [LiquidExtensionProfile.standard, .closedSystemV1] {
                    let old = try observe { try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                    let new = try observe {
                        let invocation = try SONativeInvocation(text: source, name: "filter-header", limits: .default)
                        return try invocation.finish(mode: mode, extensionProfile: profile).template
                    }
                    try require(old.outcome == "admitted" && new.outcome == "admitted" &&
                                old.filterNames == ["a?"] && new.filterNames == old.filterNames,
                                "Header filter authority differs")
                    headerRows += 1
                }
            }
        }

        // Registration is an existing synchronous configuration operation;
        // it must not acquire a new cancellation/error precedence merely
        // because the old synthetic lexer is removed.
        let cancelledRegistration = Task { () throws -> Int in
            withUnsafeCurrentTask { $0?.cancel() }
            var observations = 0
            for name in ["host_echo", "a?", long, "if", "a-0", ""] {
                let old = legacyIdentifier(name) && !standardFilterNames.contains(name)
                let actual = try registered(name)
                try require(old == actual, "Cancelled registration differs from historical admission")
                observations += 1
            }
            return observations
        }
        let registrationCancellationRows = try await cancelledRegistration.value

        // W1.2 doc-owner witnesses: a name is not an opening directive.
        // Test actual opaque ownership, inspection and rendering. The legacy
        // parser is still a historical comparator, not an authority to open
        // a doc block from another tag's final identifier.
        let docEngine = try LiquidEngine(filters: [
            LiquidFilter("doc") { _, _, _ in "D" },
            LiquidFilter("enddoc") { _, _, _ in "E" }
        ], strictFilters: true)
        let docCases: [(id: String, source: String, output: String?, filters: [String], opaque: Int)] = [
            ("doc-output", "{{ '' | doc }}", "D", ["doc"], 0),
            ("doc-assign", "{% assign x = '' | doc %}{{ x }}", "D", ["doc"], 0),
            ("doc-echo", "{% echo '' | doc %}", "D", ["doc"], 0),
            ("doc-assign-before-real-doc", "{% assign x = '' | doc %}{{ x }}LIVE{% doc %}{{ '' | hidden }}{% enddoc %}TAIL",
                "DLIVETAIL", ["doc"], 1),
            ("doc-echo-before-real-doc", "{% echo '' | doc %}LIVE{% doc %}{{ '' | hidden }}{% enddoc %}TAIL",
                "DLIVETAIL", ["doc"], 1),
            ("real-doc-inert", "a{% doc %}{{ '' | hidden }}{% enddoc %}b", "ab", [], 1),
            ("doc-literal", "{% echo 'doc' %}", "doc", [], 0),
            ("enddoc-filter", "{{ '' | enddoc }}", "E", ["enddoc"], 0),
            ("real-doc-unclosed", "{% doc %}{{ '' | hidden }}", nil, [], 0),
            ("real-doc-nested", "{% doc %}{% doc %}{% enddoc %}{% enddoc %}", nil, [], 0)
        ]
        var docOwnership: [[String: Any]] = []
        var docOwnershipMismatches = 0
        var docRejectionExact = 0
        for item in docCases {
            for (mode, modeName) in [(LiquidSyntaxMode.lax, "lax"), (.strict, "strict"), (.strict2, "strict2")] {
                for (profile, profileName) in [(LiquidExtensionProfile.standard, "standard"), (.closedSystemV1, "closedSystemV1")] {
                    let old = try observe { try historicalTemplate(item.source, syntaxMode: mode, extensionProfile: profile) }
                    var row: [String: Any] = [
                        "id": item.id, "source": item.source, "sourceBytes": Array(item.source.utf8),
                        "mode": modeName, "profile": profileName,
                        "legacy": try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)),
                        "expectedOutput": item.output.map { $0 as Any } ?? NSNull(),
                        "expectedFilters": item.filters, "expectedDocOwners": item.opaque
                    ]
                    if item.output != nil {
                        let invocation = try SONativeInvocation(text: item.source, name: "doc-owner", limits: .default)
                        let result = try invocation.finish(mode: mode, extensionProfile: profile)
                        let inspection = try docEngine.inspect(result.template)
                        let output = try await docEngine.render(result.template)
                        var opaque = 0
                        var denied = 0
                        for index in 0..<result.tape.partCount {
                            let part = try result.tape.part(at: index)
                            let event = try result.tape.event(at: part.frame)
                            if event.protection == .doc {
                                opaque += 1
                                do {
                                    _ = try result.tape.ownedPayload(frame: part.frame, source: result.tape.sourceBuffer)
                                } catch SPFailure.invalidOwnership {
                                    denied += 1
                                }
                            }
                        }
                        let passed = output == item.output && inspection.filterNames == item.filters &&
                            opaque == item.opaque && denied == opaque &&
                            result.template.source.utf8.elementsEqual(item.source.utf8)
                        row["nativeOutcome"] = "output"
                        row["nativeOutput"] = output
                        row["nativeFilters"] = inspection.filterNames
                        row["nativeDocOwners"] = opaque
                        row["deniedDocPayloads"] = denied
                        row["passed"] = passed
                        if !passed { docOwnershipMismatches += 1 }
                    } else {
                        let new = try observe {
                            let invocation = try SONativeInvocation(text: item.source, name: "doc-owner-reject", limits: .default)
                            return try invocation.finish(mode: mode, extensionProfile: profile).template
                        }
                        row["nativeOutcome"] = new.outcome
                        row["nativeReason"] = new.reason ?? ""
                        // Preserve the historical Swift public projection for
                        // genuine invalid doc blocks. This is separate from
                        // the intentional positive filter-owner correction.
                        let expected: String
                        if mode == .strict2 {
                            expected = item.id == "real-doc-nested"
                                ? "Syntax Error in 'doc' - Nested doc tags are not allowed [1,1]"
                                : "'doc' tag was never closed [1,1]"
                        } else {
                            let delimiter = item.id == "real-doc-nested" ? "nested doc" : "doc"
                            expected = "Unclosed delimiter '\(delimiter)' [nil,nil]"
                        }
                        let passed = old.outcome == "syntax" && new.outcome == "syntax" &&
                            old.reason == expected && new.reason == expected &&
                            old.filterNames.isEmpty && new.filterNames.isEmpty
                        row["passed"] = passed
                        row["expectedSwiftReason"] = expected
                        if passed { docRejectionExact += 1 }
                        if !passed { docOwnershipMismatches += 1 }
                    }
                    docOwnership.append(row)
                }
            }
        }

        // A named original source and a nonzero UTF-8 opening offset
        // exercise the rejection-only carrier, not a fabricated extent.
        // Genuine doc rejection must not obtain a sealed frame tape.
        let identity = DiagnosticSourceIdentity.partial(ScalarKey("e\u{301}"))
        let prefix = "é\n😀 "
        var docOriginRows: [[String: Any]] = []
        var docOriginMismatches = 0
        for nested in [false, true] {
            let suffix = nested ? "{% doc %}{% doc %}{% enddoc %}{% enddoc %}"
                                : "{% doc %}{{ '' | hidden }}"
            let source = prefix + suffix
            let openingOffset = prefix.utf8.count
            let bodyStart = openingOffset + "{% doc %}".utf8.count
            for (mode, modeName) in [(LiquidSyntaxMode.lax, "lax"), (.strict, "strict"), (.strict2, "strict2")] {
                let old = try observe { try historicalTemplate(source, syntaxMode: mode) }
                var matched = false
                var typed = false
                do {
                    let invocation = try SONativeInvocation(text: source, name: "doc-origin",
                        diagnosticIdentity: identity, limits: .default)
                    _ = try invocation.finishRetainingDiagnostics(mode: mode)
                } catch let diagnostic as SONativeDiagnostic {
                    if diagnostic.sourceIdentity == identity, case .lexical(let error) = diagnostic.reason {
                        switch error {
                        case .unclosedDelimiter(let delimiter, let offset):
                            typed = mode != .strict2 && offset == bodyStart &&
                                delimiter == (nested ? "nested doc" : "doc")
                        case .invalidDocNesting(let opening):
                            typed = mode == .strict2 && nested && opening.type == .tagStart &&
                                opening.position == openingOffset && opening.line == 2 && opening.column == 3
                        case .unclosedShopifyBlock(let tag, let opening):
                            typed = mode == .strict2 && !nested && tag == "doc" && opening.type == .tagStart &&
                                opening.position == openingOffset && opening.line == 2 && opening.column == 3
                        default: break
                        }
                    }
                    let new = try observe { throw diagnostic.projected() }
                    matched = old.outcome == "syntax" && new.outcome == "syntax" &&
                        old.reason == new.reason && old.filterNames.isEmpty && new.filterNames.isEmpty
                }
                let passed = matched && typed
                if !passed { docOriginMismatches += 1 }
                docOriginRows.append(["nested": nested, "mode": modeName, "source": source,
                                      "exactPublicProjection": matched, "typedOrigin": typed, "passed": passed])
            }
        }

        let encoder = JSONEncoder()
        let admissionData = try encoder.encode(admissions)
        let routeData = try encoder.encode(routes)
        let neighborData = try encoder.encode(neighborRows)
        let report: [String: Any] = [
            "scope": "SP03.5 W1.2A filter-neighbor closure and doc-owner witnesses",
            "uniqueNames": names.count,
            "registrationMismatches": mismatches,
            "routeObservations": routes.count,
            "routeClasses": counts,
            "unexpectedRouteMismatches": unexpectedRouteMismatches,
            "knownDocRows": knownDocRows,
            "predicateRows": predicateRows,
            "reservedRows": reservedRows,
            "predicateRenders": predicateRenders,
            "headerRows": headerRows,
            "registrationCancellationRows": registrationCancellationRows,
            "neighborObservations": neighborRows.count,
            "neighborDifferences": neighborRows.filter { $0.classification == "neighborDifference" }.count,
            "neighbors": try JSONSerialization.jsonObject(with: neighborData),
            "neighborContractMismatches": neighborContractMismatches,
            "docOwnershipObservations": docOwnership.count,
            "docOwnershipMismatches": docOwnershipMismatches,
            "docOwnership": docOwnership,
            "docRejectionExact": docRejectionExact,
            "docOriginObservations": docOriginRows.count,
            "docOriginMismatches": docOriginMismatches,
            "docOrigins": docOriginRows,
            "scannerControls": 4,
            "longNameWork": work,
            "admissions": try JSONSerialization.jsonObject(with: admissionData),
            "routes": try JSONSerialization.jsonObject(with: routeData)
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
        try require(mismatches == 0, "Registration candidate differs from the retained oracle")
        try require(names.count == 253 && routes.count == 3294 &&
                    admissions.filter { $0.legacyIdentifier }.count == 143 &&
                    admissions.filter { $0.legacyRegistration }.count == 82,
                    "Frozen D3A name/route population changed")
        try require(unexpectedRouteMismatches == 0 && predicateRows == 162 &&
                    reservedRows == 720 && knownDocRows == 12 &&
                    counts == ["bothAcceptedExact": 2562, "bothRejectedExact": 720, "nativeOnly": 12],
                    "Name routing differs outside the retained doc-owner boundary")
        try require(predicateRenders == 81 && headerRows == 18 &&
                    registrationCancellationRows == 6 && neighborRows.count == 18,
                    "Incomplete shared-authority controls")
        try require(neighborContractMismatches == 0 &&
                    neighborRows.allSatisfy { $0.classification == "exact" },
                    "Frozen neighbor diagnostic contract differs")
        try require(docOwnership.count == 60 && docOwnershipMismatches == 0 &&
                    docRejectionExact == 12,
                    "Doc owner or genuine-doc rejection contract differs")
        try require(docOriginRows.count == 6 && docOriginMismatches == 0,
                    "Doc rejection typed source identity or public projection differs")
    }
}
