// SPDX-License-Identifier: Apache-2.0
// Decides whether a render may reach an application filter. Only application
// filters and host objects can suspend, so a render that reaches neither runs
// on the generated synchronous path (Scripts/generate_sync_renderer.py).

/// The application (non-standard) filter names an AST calls. Parsed templates get
/// the same set from the compiler's validation walk (`LiquidTemplate.calledFilters`).
internal func calledFilterNames(_ ast: ASTNode) -> Set<ScalarKey> {
    var names: Set<ScalarKey> = []
    var nodes = [ast]
    var expressions: [LiquidExpression] = []
    while let node = nodes.popLast() {
        nodes.append(contentsOf: node.children)
        expressions.append(contentsOf: node.expressions)
    }
    while let expression = expressions.popLast() {
        switch expression {
        case .variable, .literal: break
        case .binary(let left, _, let right), .unknownCondition(let left, _, let right), .range(let left, let right):
            expressions.append(left); expressions.append(right)
        case .unary(_, let value), .systemAccess(let value, _): expressions.append(value)
        case .access(let value, let key, _): expressions.append(value); expressions.append(key)
        case .filtered(let value, let pipeline):
            expressions.append(value)
            for filter in pipeline {
                if !filter.isStandard { names.insert(ScalarKey(filter.name.string)) }
                expressions.append(contentsOf: filter.arguments)
                expressions.append(contentsOf: filter.namedArguments.map(\.value))
            }
        case .call(_, let arguments): expressions.append(contentsOf: arguments.map(\.value))
        case .test(let value, _): expressions.append(value)
        }
    }
    return names
}

extension TemplateLoader {
    /// Whether a partial this loader can select may call one of `filters`.
    /// Unparsed sources are checked by a literal byte search, which can only
    /// over-report; exact registries are not inspected and always report true.
    func mayCallFilter(in filters: [ScalarKey: LiquidFilter]) -> Bool {
        guard !filters.isEmpty else { return false }
        switch self {
        case .legacy(let templates):
            return templates.templates.values.contains { $0.callsAny(of: filters) }
        case .sources(let sources):
            return sources.sources.values.contains { source in
                filters.keys.contains { literalContains(source, $0.string) }
            }
        case .exact:
            return true
        }
    }
}

extension LiquidTemplate {
    /// Whether this template calls any of `filters` by name.
    func callsAny(of filters: [ScalarKey: LiquidFilter]) -> Bool {
        // Probe with the smaller side: engines usually register few filters.
        if filters.count < calledFilters.count { return filters.keys.contains { calledFilters.contains($0) } }
        return calledFilters.contains { filters[$0] != nil }
    }
}
