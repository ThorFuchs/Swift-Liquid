// SPDX-License-Identifier: Apache-2.0
// Focused SP03.4 development controls; not linked by the production package.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct CompositionFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw CompositionFailure(description: why) }
}
private func native(_ text: String, mode: LiquidSyntaxMode, limits: LiquidLimits = .default,
                    ceiling: Int? = nil,
                    checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "root", limits: limits,
                                            workCeiling: ceiling, checkpoint: checkpoint)
    return try invocation.finish(mode: mode)
}
private func rejected(_ operation: () throws -> Void) throws -> String {
    do {
        try operation()
        throw CompositionFailure(description: "Invalid source published an AST")
    } catch LiquidError.syntax(let message, _, _) {
        return message
    }
}
private final class CompositionTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    func hit(_ name: String) { lock.lock(); defer { lock.unlock() }; calls.append(name) }
    func take() -> [String] { lock.lock(); defer { lock.unlock() }; let value = calls; calls.removeAll(); return value }
}
private struct Vector {
    let id: String
    let source: String
    let partials: [String: String]
    let legacy: String
    let exact: String
    init(_ id: String, _ source: String, _ partials: [String: String], _ legacy: String, exact: String? = nil) {
        self.id = id; self.source = source; self.partials = partials
        self.legacy = legacy; self.exact = exact ?? legacy
    }
}

@main struct CompositionGrammarControls {
    static func main() async throws {
        let engine = LiquidEngine()
        let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
        let context: LiquidObject = ["items": ["a", "b"], "one": 1, "a": "outer",
            "value": "v", "item": "outer", "tpl": "product", "featured": "Widget",
            "card": ["template": "card", "title": "Widget"], "choices": ["unused", "sidebar"]]
        let common: [Vector] = [
            .init("include-literal", "{% include 'p' %}", ["p": "P"], "P"),
            .init("render-literal", "{% render 'p' %}", ["p": "P"], "P"),
            .init("include-variable", "{% include tpl %}", ["product": "D"], "D"),
            .init("include-loader-policy", "{% include tpl %}", ["product": "D", "tpl": "L"], "D", exact: "L"),
            .init("include-computed", "{% include card.template, title: card.title %}|{% include choices[1] %}",
                  ["card": "Card: {{ title }}", "sidebar": "Side"], "Card: Widget|Side"),
            .init("include-with", "{% include 'p' with value as item, prefix: '>' %}", ["p": "{{ prefix }}[{{ item }}]"], ">[v]"),
            .init("render-with", "{% render 'p' with value as item, prefix: '>' %}", ["p": "{{ prefix }}[{{ item }}]"], ">[v]"),
            .init("include-for", "{% include 'p' for items as item, prefix: '>' %}", ["p": "{{ prefix }}[{{ item }}]"], ">[a]>[b]"),
            .init("render-for", "{% render 'p' for items as item, prefix: '>' %}", ["p": "{{ prefix }}[{{ item }}]"], ">[a]>[b]"),
            .init("include-for-filter", "{% include 'p' for items | reverse as item %}", ["p": "[{{ item }}]"], "[b][a]"),
            .init("render-for-range", "{% render 'p' for (1..2) as item %}", ["p": "{{ item }}:{{ forloop.index }}"], "1:12:2"),
            .init("render-for-scalar", "{% render 'p' for 'abc' as item %}", ["p": "{{ item }}:{{ forloop.index }}"], "abc:"),
            .init("include-for-scalar", "{% include 'p' for value as item %}", ["p": "[{{ item }}]"], "[v]"),
            .init("include-sequential-binding", "{% include 'p', a: one, b: a %}|{{ a }}",
                  ["p": "{{ a }}-{{ b }}"], "1-1|outer", exact: "1-outer|outer"),
            .init("include-duplicate-binding", "{% include 'p', a: 'A', b: 'B', a: 'C' %}",
                  ["p": "{{ a }}:{{ b }}"], "C:B"),
            .init("render-duplicate-binding", "{% render 'p', a: 'A', b: 'B', a: 'C' %}",
                  ["p": "{{ a }}:{{ b }}"], "C:B"),
            .init("dynamic-default-alias", "{% include tpl with featured, tpl: 'named' %}",
                  ["product": "{{ product }}|{{ tpl }}"], "Widget|named"),
            .init("include-mutation", "{% assign x = 'outer' %}{% include 'p' %}{{ x }}",
                  ["p": "{% assign x = 'inner' %}"], "inner"),
            .init("render-isolation", "{% assign x = 'outer' %}{% render 'p' %}{{ x }}",
                  ["p": "{% assign x = 'inner' %}"], "outer"),
            .init("nested-render", "{% include 'p' %}", ["p": "P{% render 'q' %}", "q": "Q"], "PQ"),
            .init("include-conditional", "{% if true %}{% include 'p' %}{% endif %}", ["p": "P"], "P"),
            .init("include-capture", "{% capture c %}{% include 'p' %}{% endcapture %}{{ c }}", ["p": "P"], "P"),
            .init("render-contained-break", "{% for i in (1..3) %}{{ i }}{% render 'p' %}{{ i }}{% endfor %}",
                  ["p": "{% break %}"], "112233"),
            .init("include-propagated-break", "{% for i in (1..3) %}{{ i }}{% include 'p' %}{{ i }}{% endfor %}",
                  ["p": "{% break %}"], "1"),
            .init("multiline-composition", "{% liquid\ninclude 'p'\nrender 'q'\n%}", ["p": "P", "q": "Q"], "PQ"),
            .init("opaque-composition", "{% comment %}{% include 'missing' %}{% endcomment %}{% render 'p' %}", ["p": "P"], "P"),
            .init("quoted-punctuation", "{% render 'p' a:'!' b:'~' %}", ["p": "{{ a }}:{{ b }}"], "!:~"),
            .init("trailing-comma", "{% render 'p', a:'A', %}", ["p": "{{ a }}"], "A")
        ]
        let lax: [Vector] = [
            .init("include-lax-junk", "{% include 'p' !!! a:'A' ~~~ b:'B' %}", ["p": "{{ a }}:{{ b }}"], "A:B"),
            .init("render-lax-junk", "{% render 'p' !!! a:'A' ~~~ b:'B' %}", ["p": "{{ a }}:{{ b }}"], "A:B"),
            .init("variable-lax-junk", "{% include tpl !!! %}", ["product": "P"], "P")
        ]
        let strict2: [Vector] = [
            .init("include-alias-alone", "{% include 'p' as entry %}", ["p": "P"], "P"),
            .init("render-alias-alone", "{% render 'p' as entry %}", ["p": "P"], "P")
        ]
        let invalid: [(String, String)] = [
            ("include-empty", "{% include %}"),
            ("render-empty", "{% render %}"),
            ("render-variable", "{% render tpl %}"),
            ("render-number", "{% render 1 %}"),
            ("include-initial-junk", "{% include !!! 'p' %}"),
            ("render-initial-junk", "{% render !!! 'p' %}"),
            ("include-comparison-tail", "{% include 'p' != 1 %}"),
            ("include-missing-colon", "{% include 'p' a %}"),
            ("render-missing-colon", "{% render 'p' a %}"),
            ("include-missing-value", "{% include 'p' a: %}"),
            ("render-missing-value", "{% render 'p' a: %}"),
            ("include-missing-with", "{% include 'p' with %}"),
            ("render-missing-for", "{% render 'p' for %}"),
            ("include-reference-pipe", "{% include tpl | upcase %}"),
            ("render-for-pipe", "{% render 'p' for items | reverse %}")
        ]
        let strictRejects: [(String, String)] = [
            ("include-strict-junk", "{% include 'p' !!! a:'A' %}"),
            ("render-strict-junk", "{% render 'p' ~~~ a:'A' %}")
        ]
        let strict2Reasons: [(String, String, String)] = [
            ("strict2-render-empty", "{% render %}", "Expected string but found end_of_string"),
            ("strict2-render-variable", "{% render tpl %}", "Expected string literal"),
            ("strict2-include-attribute-end", "{% include 'p' a %}", "Expected colon but found end_of_string"),
            ("strict2-render-attribute-comma", "{% render 'p' a, %}", "Expected colon but found comma"),
            ("strict2-include-alias-number", "{% include 'p' as 42 %}", "Expected id but found number"),
            ("strict2-render-alias-string", "{% render 'p' as 'x' %}", "Expected id but found string"),
            ("strict2-include-pipe", "{% include tpl | %}", "Expected end_of_string but found pipe"),
            ("strict2-render-pipe", "{% render 'p' | %}", "Expected end_of_string but found pipe")
        ]

        var rows: [[String: Any]] = []
        func report(_ id: String, _ mode: LiquidSyntaxMode, _ status: String, _ error: String? = nil) {
            var row: [String: Any] = ["id": id, "mode": mode.rawValue, "status": status]
            if let error { row["error"] = error }
            rows.append(row)
        }
        for mode in modes {
            let vectors = common + (mode == .lax ? lax : []) + (mode == .strict2 ? strict2 : [])
            for vector in vectors {
                do {
                    let before = try historicalTemplate(vector.source, syntaxMode: mode)
                    let after = try native(vector.source, mode: mode)
                    let oldPartials = try vector.partials.mapValues { try historicalTemplate($0, syntaxMode: mode) }
                    let newPartials = try vector.partials.mapValues { try native($0, mode: mode).template }
                    let a = try await engine.renderWithDiagnostics(before, context: context, templates: oldPartials)
                    let b = try await engine.renderWithDiagnostics(after.template, context: context, templates: newPartials)
                    try require(a.output.utf8.elementsEqual(vector.legacy.utf8) && b.output.utf8.elementsEqual(a.output.utf8),
                                "Parsed bundle output: \(a.output.debugDescription) -> \(b.output.debugDescription)")
                    try require(a.diagnostics.isEmpty && b.diagnostics.isEmpty && after.recoveries.isEmpty, "Unexpected diagnostics")
                    let oldRegistry = try LiquidTemplateRegistry(oldPartials.map { .init($0.key, .parsed($0.value)) })
                    let newRegistry = try LiquidTemplateRegistry(newPartials.map { .init($0.key, .parsed($0.value)) })
                    let c = try await engine.renderWithDiagnostics(before, context: context, registry: oldRegistry, syntaxMode: mode)
                    let d = try await engine.renderWithDiagnostics(after.template, context: context, registry: newRegistry, syntaxMode: mode)
                    try require(c.output.utf8.elementsEqual(vector.exact.utf8) && d.output.utf8.elementsEqual(c.output.utf8) &&
                                c.diagnostics.isEmpty && d.diagnostics.isEmpty, "Exact registry output or diagnostics differs")
                    let direct = try await engine.render(after.template, context: context, templates: newPartials)
                    try require(direct.utf8.elementsEqual(vector.legacy.utf8), "Raising render output differs")
                    // Lazy source partials deliberately still use the public
                    // production parser until SP04; only the root is native here.
                    let lazyBefore = try await engine.render(before, context: context, partialSources: vector.partials)
                    let lazyAfter = try await engine.render(after.template, context: context, partialSources: vector.partials)
                    try require(lazyBefore.utf8.elementsEqual(vector.legacy.utf8) && lazyAfter.utf8.elementsEqual(lazyBefore.utf8), "Lazy loader integration differs")
                    try require(try engine.inspect(before) == engine.inspect(after.template), "Root inspection differs")
                    try require(try engine.inspectDependencies(before, templates: oldPartials) ==
                                engine.inspectDependencies(after.template, templates: newPartials), "Parsed dependency graph differs")
                    try require(try engine.inspectDependencies(before, registry: oldRegistry, syntaxMode: mode) ==
                                engine.inspectDependencies(after.template, registry: newRegistry, syntaxMode: mode), "Exact dependency graph differs")
                    let oldMetrics = try await engine.renderWithMetrics(before, context: context, templates: oldPartials)
                    let newMetrics = try await engine.renderWithMetrics(after.template, context: context, templates: newPartials)
                    try require(oldMetrics.metrics.renderSteps == newMetrics.metrics.renderSteps &&
                                oldMetrics.output.utf8.elementsEqual(newMetrics.output.utf8), "Render work differs")
                    report(vector.id, mode, "passed")
                } catch { report(vector.id, mode, "failed", String(describing: error)) }
            }

            for (id, source) in invalid + (mode == .lax ? [] : strictRejects) {
                do {
                    _ = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                    _ = try rejected { _ = try native(source, mode: mode) }
                    report(id, mode, "passed")
                } catch { report(id, mode, "failed", String(describing: error)) }
            }
            if mode == .strict2 {
                for (id, source, expected) in strict2Reasons {
                    do {
                        let before = try rejected { _ = try historicalTemplate(source, syntaxMode: mode) }
                        let after = try rejected { _ = try native(source, mode: mode) }
                        try require(before == expected && after == expected, "Typed reason differs: \(before) -> \(after)")
                        report(id, mode, "passed")
                    } catch { report(id, mode, "failed", String(describing: error)) }
                }
            }

            do {
                let source = "{% include card.template, title: card.title %}"
                let trace = CompositionTrace()
                let host = LiquidHostObject("card", properties: [
                    LiquidHostProperty("template") { trace.hit("template"); return "p" },
                    LiquidHostProperty("title") { trace.hit("title"); return "T" }
                ])
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let p = "{{ title }}"
                let oldPartial = try historicalTemplate(p, syntaxMode: mode)
                let newPartial = try native(p, mode: mode).template
                let inspection = try engine.inspect(new.template)
                let graph = try engine.inspectDependencies(new.template, templates: ["p": newPartial])
                try require(trace.take().isEmpty && inspection.hasDynamicPartials &&
                            graph.edges.isEmpty && graph.dynamicReferences == [.root], "Parse/inspection evaluated a partial reference")
                let a = try await engine.render(old, hostObjects: [host], templates: ["p": oldPartial])
                let oldCalls = trace.take()
                let b = try await engine.render(new.template, hostObjects: [host], templates: ["p": newPartial])
                try require(a == "T" && b == a && oldCalls == ["template", "title"] && trace.take() == oldCalls,
                            "Host evaluation order or authority changed")
                report("host-authority-and-order", mode, "passed")
            } catch { report("host-authority-and-order", mode, "failed", String(describing: error)) }

            do {
                let source = "{% include settings.name %}"
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let registry = try LiquidTemplateRegistry([
                    .init("é", .parsed(try native("A", mode: mode).template)),
                    .init("e\u{301}", .parsed(try native("B", mode: mode).template))
                ])
                let values: LiquidObject = ["settings": ["name": "e\u{301}"]]
                let a = try await engine.render(old, context: values, registry: registry, syntaxMode: mode)
                let b = try await engine.render(new.template, context: values, registry: registry, syntaxMode: mode)
                try require(a == "B" && b == a, "Exact UTF-8 registry identity changed")
                report("exact-unicode-name", mode, "passed")
            } catch { report("exact-unicode-name", mode, "failed", String(describing: error)) }

            do {
                let source = "{% render 'p' %}|{% include 'ok' %}"
                let partial = "P\n{% include 'ok' %}\nQ"
                let old = try historicalTemplate(source, syntaxMode: mode)
                let new = try native(source, mode: mode)
                let oldPartials = ["p": try historicalTemplate(partial, syntaxMode: mode), "ok": try historicalTemplate("OK", syntaxMode: mode)]
                let newPartials = ["p": try native(partial, mode: mode).template, "ok": try native("OK", mode: mode).template]
                let a = try await engine.renderWithDiagnostics(old, templates: oldPartials)
                let b = try await engine.renderWithDiagnostics(new.template, templates: newPartials)
                try require(a.output.utf8.elementsEqual(b.output.utf8) && a.diagnostics == b.diagnostics &&
                            b.diagnostics.count == 1 && b.diagnostics.first?.message == "include usage is not allowed in this context" &&
                            b.diagnostics.first?.line == 2 && b.diagnostics.first?.templateName == "p", "Render isolation diagnostic changed")
                report("isolated-render-diagnostic", mode, "passed")
            } catch { report("isolated-render-diagnostic", mode, "failed", String(describing: error)) }

            do {
                let old = try historicalTemplate("{% include nil %}", syntaxMode: mode)
                let new = try native("{% include nil %}", mode: mode)
                let a = try await engine.renderWithDiagnostics(old)
                let b = try await engine.renderWithDiagnostics(new.template)
                try require(a.diagnostics == b.diagnostics && a.output.utf8.elementsEqual(b.output.utf8) &&
                            b.diagnostics.first?.message.contains("Illegal template name") == true, "Dynamic invalid name changed phase")
                report("dynamic-name-runtime-error", mode, "passed")
            } catch { report("dynamic-name-runtime-error", mode, "failed", String(describing: error)) }
        }

        do {
            let source = "{% include card.template with value as item, a:1, b:a, a:2, _for:'f', _with:'w' %}"
            let result = try native(source, mode: .strict2)
            guard case .template(let nodes) = result.template.ast, nodes.count == 1,
                  case .include(let name, let reference, let args?, let alias, let isRender, let location) = nodes[0] else {
                throw CompositionFailure(description: "Composition AST shape")
            }
            try require(name.isEmpty && reference == .access(expr: .variable(InlineString("card")),
                        key: .literal(.string(InlineString("template"))), command: true) &&
                        args.order == ["a", "b", "_for", "_with"] &&
                        args["a"] == .literal(.integer(2)) && args["b"] == .variable(InlineString("a")) &&
                        args.withExpression == .variable(InlineString("value")) && args.forExpression == nil &&
                        alias?.string == "item" && !isRender && location?.hasOriginalSource == true,
                        "Reference, binding order, alias, or source origin differs")
            report("ordered-binding-ast", .strict2, "passed")
        } catch { report("ordered-binding-ast", .strict2, "failed", String(describing: error)) }

        do {
            let result = try native("{% render 'p' for items as entry, a:1 %}", mode: .strict2)
            guard case .template(let nodes) = result.template.ast, nodes.count == 1,
                  case .include(let name, let reference, let args?, let alias, let isRender, _) = nodes[0] else {
                throw CompositionFailure(description: "Render AST shape")
            }
            try require(name.equals("p") && reference == .literal(.string(InlineString("p"))) &&
                        args.forExpression == .variable(InlineString("items")) && args.withExpression == nil &&
                        args.order == ["a"] && alias?.string == "entry" && isRender, "Render flag or typed for binding lost")
            report("render-ast", .strict2, "passed")
        } catch { report("render-ast", .strict2, "failed", String(describing: error)) }

        do {
            let source = "{% include 'p' " + String(repeating: "a:'x', ", count: 128) + "b:'y' %}"
            let first = try native(source, mode: .strict2)
            let total = first.work.reduce(0, +)
            let exact = try native(source, mode: .strict2, ceiling: total)
            try require(exact.work == first.work, "Work accounting at exact ceiling")
            do { _ = try native(source, mode: .strict2, ceiling: total - 1); throw CompositionFailure(description: "Exhaustion published AST") }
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
            try require(await cancelled.value, "Cancellation during binding work did not remain terminal")
            report("composition-work-cancellation", .strict2, "passed")
        } catch { report("composition-work-cancellation", .strict2, "failed", String(describing: error)) }

        let failures = rows.filter { ($0["status"] as? String) != "passed" }
        print(String(decoding: try JSONSerialization.data(withJSONObject: [
            "scope": "SP03.4 focused development only", "rows": rows, "total": rows.count,
            "passed": rows.count - failures.count, "failed": failures.count
        ], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        if !failures.isEmpty { exit(1) }
    }
}
