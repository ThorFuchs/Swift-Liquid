// SPDX-License-Identifier: Apache-2.0

/// Immutable syntactic references from one parsed template, without evaluating it.
/// Lists are unique by exact UTF-8 spelling and sorted in ascending UTF-8 order.
/// Inspection does not follow partials or determine which paths execute.
public struct LiquidTemplateInspection: Sendable, Equatable {
    /// Variable roots read by AST expressions, including local and dynamic lookup roots.
    /// Assignment targets, literal property names and counter names are not reads.
    public let variableRoots: [String]
    /// Filter names as written, including unknown or application-supplied filters.
    public let filterNames: [String]
    /// String-literal include/render names, without path or suffix normalization.
    public let literalPartialNames: [String]
    /// Whether any include uses a nonliteral template reference.
    public let hasDynamicPartials: Bool
    /// Application tag names used in the template, including a replaced `include`.
    /// Their partial references count as partials above.
    public let customTagNames: [String]
    /// Whether any application tag takes `.raw` markup, which inspection cannot read.
    public let hasOpaqueTags: Bool
    /// The literal layout name of a `{% layout %}` tag (`layouts` profile), if any. A
    /// nonliteral name sets ``hasDynamicPartials`` instead. Layout and embed names
    /// are also listed in ``literalPartialNames``.
    public let layoutName: String?
    /// Names of the blocks the template defines or fills (`layouts` profile); the
    /// anonymous block is not listed.
    public let blockNames: [String]
    /// Literal names of the parts the template marks (`parts` profile). A part with a
    /// nonliteral name sets ``hasDynamicPartNames``.
    public let partNames: [String]
    /// Whether a `part` tag's name is an expression other than a string literal.
    public let hasDynamicPartNames: Bool

    internal init(variableRoots: [String], filterNames: [String], literalPartialNames: [String],
                  hasDynamicPartials: Bool, customTagNames: [String], hasOpaqueTags: Bool,
                  layoutName: String? = nil, blockNames: [String] = [],
                  partNames: [String] = [], hasDynamicPartNames: Bool = false) {
        self.variableRoots = variableRoots
        self.filterNames = filterNames
        self.literalPartialNames = literalPartialNames
        self.hasDynamicPartials = hasDynamicPartials
        self.customTagNames = customTagNames
        self.hasOpaqueTags = hasOpaqueTags
        self.layoutName = layoutName
        self.blockNames = blockNames
        self.partNames = partNames
        self.hasDynamicPartNames = hasDynamicPartNames
    }

    /// Compares exact spellings, without Unicode canonical-equivalence folding.
    /// - Parameters:
    ///   - lhs: Left value, compared using exact UTF-8 spellings.
    ///   - rhs: Right value, compared using exact UTF-8 spellings.
    /// - Returns: Whether all identity and retained-content fields are equal.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        func equal(_ left: [String], _ right: [String]) -> Bool {
            left.count == right.count && zip(left, right).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
        }
        return equal(lhs.variableRoots, rhs.variableRoots)
            && equal(lhs.filterNames, rhs.filterNames)
            && equal(lhs.literalPartialNames, rhs.literalPartialNames)
            && lhs.hasDynamicPartials == rhs.hasDynamicPartials
            && equal(lhs.customTagNames, rhs.customTagNames)
            && lhs.hasOpaqueTags == rhs.hasOpaqueTags
            && lhs.layoutName.map { Array($0.utf8) } == rhs.layoutName.map { Array($0.utf8) }
            && equal(lhs.blockNames, rhs.blockNames)
            && equal(lhs.partNames, rhs.partNames)
            && lhs.hasDynamicPartNames == rhs.hasDynamicPartNames
    }
}

internal func inspectTemplate(_ ast: ASTNode, limits: LiquidLimits) throws -> LiquidTemplateInspection {
    var variables: Set<ScalarKey> = []
    var filters: Set<ScalarKey> = []
    var partials: Set<ScalarKey> = []
    var dynamic = false
    var tags: Set<ScalarKey> = []
    var opaque = false
    var layout: String?
    var blocks: Set<ScalarKey> = []
    var parts: Set<ScalarKey> = []
    var dynamicParts = false
    var nodes = [(ast, 0)]
    var expressions: [(LiquidExpression, Int)] = []
    while let (node, depth) = nodes.popLast() {
        try Task.checkCancellation()
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        if case .include(_, let reference, _, _, _, _) = node {
            if case .literal(.string(let name)) = reference { partials.insert(ScalarKey(name.string)) }
            else { dynamic = true }
        }
        if case .customTag(let tag) = node, let kind = tag.definition.builtin {
            if kind == .block, !tag.markup.isEmpty { blocks.insert(ScalarKey(tag.markup)) }
            if kind == .part, let name = tag.arguments.first {
                if case .literal(.string(let literal)) = name { parts.insert(ScalarKey(literal.string)) }
                else { dynamicParts = true }
            }
            if let reference = tag.partial {
                if case .literal(.string(let name)) = reference {
                    partials.insert(ScalarKey(name.string))
                    if kind == .layout { layout = name.string }
                } else { dynamic = true }
            }
        } else if case .customTag(let tag) = node {
            tags.insert(ScalarKey(tag.definition.name))
            if tag.definition.markup == .raw { opaque = true }
            if let reference = tag.partial {
                if case .literal(.string(let name)) = reference { partials.insert(ScalarKey(name.string)) }
                else { dynamic = true }
            }
            if tag.partialTemplate != nil { dynamic = true }
        }
        for child in node.children { nodes.append((child, depth + 1)) }
        for expression in node.expressions { expressions.append((expression, 0)) }
    }
    while let (expression, depth) = expressions.popLast() {
        try Task.checkCancellation()
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        // Children are pushed directly, in the same order as before, without
        // building a temporary array per expression.
        let next = depth + 1
        switch expression {
        case .variable(let name): variables.insert(ScalarKey(name.string))
        case .literal: break
        case .binary(let left, _, let right), .unknownCondition(let left, _, let right),
             .range(let left, let right), .access(let left, let right, _):
            expressions.append((left, next)); expressions.append((right, next))
        case .unary(_, let value), .systemAccess(let value, _): expressions.append((value, next))
        case .filtered(let value, let pipeline):
            for filter in pipeline { filters.insert(ScalarKey(filter.name.string)) }
            expressions.append((value, next))
            for filter in pipeline {
                for argument in filter.arguments { expressions.append((argument, next)) }
                for named in filter.namedArguments { expressions.append((named.value, next)) }
            }
        case .call, .test:
            throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
        }
    }
    func sorted(_ values: Set<ScalarKey>) -> [String] {
        values.map(\.string).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }
    try Task.checkCancellation()
    let result = LiquidTemplateInspection(variableRoots: sorted(variables), filterNames: sorted(filters),
        literalPartialNames: sorted(partials), hasDynamicPartials: dynamic,
        customTagNames: sorted(tags), hasOpaqueTags: opaque, layoutName: layout, blockNames: sorted(blocks),
        partNames: sorted(parts), hasDynamicPartNames: dynamicParts)
    try Task.checkCancellation()
    return result
}
