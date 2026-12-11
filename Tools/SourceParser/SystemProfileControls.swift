// SPDX-License-Identifier: Apache-2.0
// Focused SP03.5A development controls; not linked by the production package.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct SystemProfileFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw SystemProfileFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, profile: LiquidExtensionProfile = .closedSystemV1,
                    limits: LiquidLimits = .default, ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode, extensionProfile: profile)
}
private func rejected(_ operation: () throws -> Void) throws -> String {
    do {
        try operation()
        throw SystemProfileFailure(description: "Invalid source published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return message
    }
}
// Keep the failure witness and its caller-owned closure on main's actor.
@MainActor
private func systemFailure(_ operation: @MainActor () async throws -> Void) async throws -> LiquidSystemError {
    do {
        try await operation()
        throw SystemProfileFailure(description: "Invalid system operation succeeded")
    } catch let error as LiquidSystemError {
        return error
    }
}
private func environment() throws -> LiquidSystemEnvironment {
    let descriptor = try LiquidSystemDescriptor([.init("title", .text("Child"))])
    let policy = try LiquidSystemPolicyIdentity(role: "content", bytes: [1], context: .htmlTextV1)
    let fragment = try LiquidSystemPolicyIdentity(role: "content", bytes: [2], context: .htmlFlowFragmentV1)
    let child: LiquidSystemValue = .decorated(.init(primary: .ordinary(.string("B")), descriptor: descriptor))
    let article: LiquidSystemValue = .decorated(.init(primary: .object([
        .init("child", child), .init("items", .array([child])),
        .init("$descriptor", .ordinary(.string("ordinary-dollar"))),
        .init("descriptor", .ordinary(.string("ordinary-name")))
    ]), descriptor: descriptor, plain: .qualified("plain"),
        htmlText: .qualified("A &amp; B", policy), html: .qualified("<b>Hi</b>", fragment)))
    let bare: LiquidSystemValue = .decorated(.init(primary: .ordinary(.string("bare"))))
    let names: LiquidSystemValue = .decorated(.init(primary: .object([.init("key", .ordinary(.string("p")))])))
    return try LiquidSystemEnvironment([.init("article", article), .init("bare", bare), .init("names", names)])
}
private struct Vector {
    let id: String
    let source: String
    let expected: String
    let partials: [String: String]
    init(_ id: String, _ source: String, _ expected: String, partials: [String: String] = [:]) {
        self.id = id; self.source = source; self.expected = expected; self.partials = partials
    }
}

@main struct SystemProfileControls {
    static func main() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("identity") { value, _, _ in value }])
        let env = try environment()
        let emptyRegistry = try LiquidTemplateRegistry([])
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let vectors: [Vector] = [
            .init("all-representations", "{{ article.$descriptor.title }}|{{ article.$plain }}|{{ article.$htmlText }}|{{ article.$html }}|{{ article['$descriptor'] }}|{{ article.descriptor }}",
                  "Child|plain|A &amp; B|<b>Hi</b>|ordinary-dollar|ordinary-name"),
            .init("value-projection", "{{ article.$value.child }}", "B"),
            .init("ordinary-child", "{{ article.child.$descriptor.title }}", "Child"),
            .init("bracket-child", "{{ article.items[0].$descriptor.title }}", "Child"),
            .init("assignment-filter", "{% assign selected = article.items | first %}{{ selected.$descriptor.title }}", "Child"),
            .init("output-filter", "{{ article.$plain | append: '!' }}", "plain!"),
            .init("filter-operand", "{{ '!' | append: article.$plain }}", "!plain"),
            .init("escaped-html", "{{ article.$htmlText | escape }}", "A &amp;amp; B"),
            .init("if-condition", "{% if article.$descriptor.title == 'Child' %}Y{% else %}N{% endif %}", "Y"),
            .init("unless-condition", "{% unless article.$plain == 'other' %}Y{% endunless %}", "Y"),
            .init("condition-rhs", "{% if 'plain' == article.$plain %}Y{% endif %}", "Y"),
            .init("capture-projection", "{% capture c %}{{ article.$plain }}{% endcapture %}{{ c }}", "plain"),
            .init("case-operand", "{% case article.$descriptor.title %}{% when 'Child' %}Y{% else %}N{% endcase %}", "Y"),
            .init("when-operand", "{% case 'Child' %}{% when article.child.$descriptor.title %}Y{% endcase %}", "Y"),
            .init("cycle-operands", "{% cycle article.$plain, 'x' %}", "plain"),
            .init("for-retains-child", "{% for x in article.items %}{{ x.$descriptor.title }}{% endfor %}", "Child"),
            .init("for-projected-collection", "{% for x in article.$value.items %}{{ x }}{% endfor %}", "B"),
            .init("tablerow-projected-collection", "{% tablerow x in article.$value.items %}{{ x }}{% endtablerow %}",
                  "<tr class=\"row1\">\n<td class=\"col1\">B</td></tr>\n"),
            .init("include-binding", "{% include 'p' label: article.$plain %}", "plain", partials: ["p": "{{ label }}"]),
            .init("computed-include", "{% include names.$value.key %}", "P", partials: ["p": "P"]),
            .init("render-with-and-partial", "{% render 'p' with article.child as item %}", "Child",
                  partials: ["p": "{{ item.$descriptor.title }}"]),
            .init("render-for-and-partial", "{% render 'p' for article.items as item %}", "Child",
                  partials: ["p": "{{ item.$descriptor.title }}"]),
            .init("multiline-system", "{% liquid\nassign item = article.child\necho item.$descriptor.title\n%}", "Child"),
            .init("opaque-dollar", "{% raw %}{{ article.$unknown }}{% endraw %}{% comment %}{{ article.$unknown }}{% endcomment %}{{ article.$plain }}",
                  "{{ article.$unknown }}plain")
        ]
        let invalid: [(String, String)] = [
            ("unknown-property", "{{ article.$unknown }}"),
            ("unknown-prefix-extension", "{{ article.$plainSuffix }}"),
            ("case-sensitive-name", "{{ article.$Plain }}"),
            ("standalone-dollar", "{{ $plain }}"),
            ("space-after-dot", "{{ article. $plain }}"),
            ("missing-name", "{{ article.$ }}"),
            ("double-dollar", "{{ article.$$plain }}"),
            ("unquoted-bracket-dollar", "{{ article[$plain] }}"),
            ("header-unknown-property", "{% assign x = article.$unknown %}"),
            ("condition-unknown-property", "{% if article.$unknown %}Y{% endif %}"),
            ("partial-unknown-property", "{% render 'p' with article.$unknown as item %}")
        ]
        let unavailable: [(String, String, LiquidSystemError)] = [
            ("value-strips-decoration", "{{ article.$value.child.$descriptor.title }}", .unavailable(property: .descriptor, state: .notAdmitted)),
            ("unadmitted-descriptor", "{{ bare.$descriptor }}", .unavailable(property: .descriptor, state: .notAdmitted)),
            ("unrequested-plain", "{{ bare.$plain }}", .unavailable(property: .plain, state: .notRequested)),
            ("custom-filter-trust-loss", "{% assign result = article.child | identity %}{{ result.$descriptor }}",
             .unavailable(property: .descriptor, state: .notAdmitted))
        ]

        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, _ error: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            rows.append(row)
        }
        for mode in modes {
            for vector in vectors {
                do {
                    let before = try historicalTemplate(vector.source, syntaxMode: mode, extensionProfile: .closedSystemV1)
                    let after = try native(vector.source, mode: mode)
                    let oldRegistry = try LiquidTemplateRegistry(vector.partials.map { key, source in
                        .init(key, .parsed(try historicalTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1)))
                    })
                    let newRegistry = try LiquidTemplateRegistry(vector.partials.map { key, source in
                        .init(key, .parsed(try native(source, mode: mode).template))
                    })
                    try require(after.template.extensionProfile == .closedSystemV1 &&
                                after.template.syntaxMode == mode &&
                                after.template.source.utf8.elementsEqual(vector.source.utf8), "Profile, mode or source changed")
                    let a = try await engine.render(before, environment: env, registry: oldRegistry)
                    let b = try await engine.render(after.template, environment: env, registry: newRegistry)
                    try require(a.utf8.elementsEqual(vector.expected.utf8) && b.utf8.elementsEqual(a.utf8),
                                "Resident render differs: \(a.debugDescription) -> \(b.debugDescription)")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "Root inspection differs")
                    let graphA = try engine.inspectDependencies(before, registry: oldRegistry, extensionProfile: .closedSystemV1)
                    let graphB = try engine.inspectDependencies(after.template, registry: newRegistry, extensionProfile: .closedSystemV1)
                    try require(graphA == graphB && after.recoveries.isEmpty, "Graph or recovery differs")
                    report(vector.id, mode, "passed")
                } catch { report(vector.id, mode, "failed", String(describing: error)) }
            }

            // Every closed property uses the public enum as the only vocabulary.
            // Check the AST, profile gate and full original property spelling.
            for property in LiquidSystemProperty.allCases {
                do {
                    let source = "{{ article.$\(property.rawValue) }}"
                    let before = try historicalTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1)
                    let after = try native(source, mode: mode)
                    guard case .template(let oldNodes) = before.ast, oldNodes.count == 1,
                          case .output(let oldExpression, _) = oldNodes[0],
                          case .template(let nodes) = after.template.ast, nodes.count == 1,
                          case .output(let expression, _) = nodes[0] else {
                        throw SystemProfileFailure(description: "System output AST shape")
                    }
                    try require(expression == .systemAccess(expr: .variable(InlineString("article")), property: property) &&
                                expression == oldExpression, "System property not a distinct typed AST node")
                    _ = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: .standard) }
                    _ = try rejected { _ = try native(source, mode: mode, profile: .standard) }
                    report("vocabulary-and-standard-gate-\(property.rawValue)", mode, "passed")
                } catch { report("vocabulary-and-standard-gate-\(property.rawValue)", mode, "failed", String(describing: error)) }
            }

            for (id, source) in invalid {
                do {
                    let before = try rejected { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1) }
                    let after = try rejected { _ = try native(source, mode: mode) }
                    if id.contains("unknown") || id == "case-sensitive-name" {
                        try require(before == "Unsupported feature: Unknown system property" && after == before,
                                    "Unknown-property reason differs: \(before) -> \(after)")
                    }
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            for (id, source, expected) in unavailable {
                do {
                    let before = try historicalTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1)
                    let after = try native(source, mode: mode)
                    let a = try await systemFailure { _ = try await engine.render(before, environment: env, registry: emptyRegistry) }
                    let b = try await systemFailure { _ = try await engine.render(after.template, environment: env, registry: emptyRegistry) }
                    try require(a == expected && b == expected, "Resident failure identity changed: \(a) -> \(b)")
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            do {
                let source = "{{ article['$descriptor'] }}|{{ article.descriptor }}"
                let ordinary = try native(source, mode: mode, profile: .standard)
                let extended = try native(source, mode: mode)
                let before = try historicalTemplate(source, syntaxMode: mode)
                let context: LiquidObject = ["article": ["$descriptor": "ordinary-dollar", "descriptor": "ordinary-name"]]
                let a = try await engine.render(before, context: context)
                let b = try await engine.render(ordinary.template, context: context)
                let c = try await engine.render(extended.template, environment: env, registry: emptyRegistry)
                guard case .template(let nodes) = ordinary.template.ast,
                      case .output(let expression, _) = nodes[0],
                      case .access(_, let key, let command) = expression else {
                    throw SystemProfileFailure(description: "Bracket key lost ordinary AST identity")
                }
                try require(key == .literal(.string(InlineString("$descriptor"))) && !command &&
                            a == "ordinary-dollar|ordinary-name" && b == a && c == a, "Quoted dollar key became a system access")
                report("ordinary-dollar-key", mode, "passed")
            } catch { report("ordinary-dollar-key", mode, "failed", String(describing: error)) }
            do {
                let extended = try native("{{ article.$plain }}", mode: mode)
                let ordinary = try native("plain", mode: mode, profile: .standard)
                let mixed = try LiquidTemplateRegistry([.init("unused", .parsed(ordinary.template))])
                let a = try await systemFailure { _ = try await engine.render(ordinary.template, environment: env, registry: emptyRegistry) }
                let b = try await systemFailure { _ = try await engine.render(extended.template, environment: env, registry: mixed) }
                try require(a == .incompatibleProfile && b == .incompatibleProfile, "Registry profile admission weakened")
                do {
                    _ = try engine.inspectDependencies(extended.template, registry: mixed, extensionProfile: .closedSystemV1)
                    throw SystemProfileFailure(description: "Mixed profile graph admitted")
                } catch LiquidSystemError.incompatibleProfile { }
                report("profile-mismatch", mode, "passed")
            } catch { report("profile-mismatch", mode, "failed", String(describing: error)) }
            do {
                let source = "{% raw %}{{ article.$unknown }}{% endraw %}{% comment %}{{ article.$plain }}{% endcomment %}"
                let invocation = try SONativeInvocation(text: source, name: "root", limits: .default)
                let result = try invocation.finish(mode: mode)
                let output = try await engine.render(result.template)
                try require(result.template.extensionProfile == .standard && output == "{{ article.$unknown }}",
                            "Default profile inferred from inert markup")
                let bad = try SONativeInvocation(text: "{{ article.$plain }}", name: "root", limits: .default)
                do {
                    _ = try bad.finish(mode: mode)
                    throw SystemProfileFailure(description: "Default profile admitted system lookup")
                } catch LiquidError.syntax { }
                report("default-profile-and-opaque-markup", mode, "passed")
            } catch { report("default-profile-and-opaque-markup", mode, "failed", String(describing: error)) }
        }

        for depth in [14, 15, 16] {
            do {
                let source = "{{ article" + String(repeating: ".$value", count: depth) + " }}"
                let limits = LiquidLimits(nestingDepth: 16)
                if depth < 16 {
                    let result = try native(source, mode: .strict2, limits: limits)
                    try validateTemplate(result.template.ast, limits: limits)
                } else {
                    do {
                        _ = try native(source, mode: .strict2, limits: limits)
                        throw SystemProfileFailure(description: "Excess system lookup depth published AST")
                    } catch LiquidError.limitExceeded("nestingDepth") { }
                }
                report("system-depth-\(depth)", .strict2, "passed")
            } catch { report("system-depth-\(depth)", .strict2, "failed", String(describing: error)) }
        }
        do {
            let source = String(repeating: "{{ article.$descriptor.title }}", count: 100)
            let first = try native(source, mode: .strict2)
            let total = first.work.reduce(0, +)
            let exact = try native(source, mode: .strict2, ceiling: total)
            try require(exact.work == first.work, "Work changed at exact ceiling")
            do { _ = try native(source, mode: .strict2, ceiling: total - 1); throw SystemProfileFailure(description: "Exhaustion published AST") }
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
            try require(await cancelled.value, "Cancellation during system lookup did not remain terminal")
            report("system-work-cancellation", .strict2, "passed")
        } catch { report("system-work-cancellation", .strict2, "failed", String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.5A focused development only", "rows": rows, "total": rows.count,
            "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
