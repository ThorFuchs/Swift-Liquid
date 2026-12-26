// SPDX-License-Identifier: Apache-2.0
//
// The opt-in `layouts` profile: layout inheritance and slots (issue #102,
// ADR 0005). The tags are parsed like application tags but rendered by the core.

/// Core tags that the renderer runs itself: the three tags of the `layouts`
/// profile and the `part` tag of the `parts` profile.
internal enum CoreTagKind: Sendable, Hashable {
    case layout
    case block
    case embed
    case part
}

extension LiquidExtensionProfile {
    static let layoutsName = "layouts"

    /// Layout inheritance and slots: the `layout`, `block` and `embed` tags.
    ///
    /// - `{% layout 'base', key: value %}` renders the template through the layout
    ///   `base`. The template's named blocks replace the layout's blocks of the same
    ///   name; everything else fills the layout's anonymous `{% block %}`.
    /// - `{% block name %}default{% endblock %}` marks a replaceable region with its
    ///   default content. Inside a replacement, `{{ block.super }}` renders the
    ///   replaced content.
    /// - `{% embed 'card', key: value %}…{% endembed %}` renders the partial `card`
    ///   like `render`, and its body fills the partial's blocks (slots). Slot content
    ///   renders in the caller's scope.
    ///
    /// Combine it with other profiles, such as `try .combining([.layouts, .jekyll])`.
    /// Templates and the layouts and partials they use must all be parsed with a
    /// profile that contains it. See Documentation/Layouts.md.
    public static let layouts: LiquidExtensionProfile = {
        func tag(_ name: String, _ kind: CoreTagKind, body: LiquidTagBody?) -> LiquidTagDefinition {
            var definition = LiquidTagDefinition(name: name, markup: .arguments, body: body) { _ in "" }
            definition.builtin = kind
            return definition
        }
        let tags = [tag("layout", .layout, body: nil), tag("block", .block, body: .liquid),
                    tag("embed", .embed, body: .liquid)]
        return LiquidExtensionProfile(builtInComponent: Component(
            name: layoutsName, filters: [:], replacedStandardFilters: [],
            tags: Dictionary(uniqueKeysWithValues: tags.map { (ScalarKey($0.name), $0) })))
    }()
}

/// Post-assembly structure for the `layouts` profile: normalizes tag markup, moves
/// the page into its `layout` tag and checks placement and name rules.
internal enum LayoutAssembly {
    struct Normalized {
        var name: String?
        var named: [(name: String, value: LiquidExpression)]
        var partial: LiquidExpression?
        var error: String?
    }

    static func normalize(_ kind: CoreTagKind, arguments: [LiquidExpression],
                          named: [(name: String, value: LiquidExpression)]) -> Normalized {
        switch kind {
        case .block:
            guard named.isEmpty else {
                return Normalized(name: "", named: [], error: "'block' takes only a block name")
            }
            switch arguments.count {
            case 0: return Normalized(name: "", named: [])
            case 1:
                if case .variable(let name) = arguments[0], isIdentifier(name.string) {
                    return Normalized(name: name.string, named: [])
                }
                if case .literal(.string) = arguments[0] {
                    return Normalized(name: "", named: [], error:
                        "'block' takes a bare block name such as {% block title %}, not a quoted string")
                }
                return Normalized(name: "", named: [], error: "'block' name must be an identifier")
            default:
                return Normalized(name: "", named: [], error: "'block' takes only a block name")
            }
        case .part:
            return Normalized(name: nil, named: named)
        case .layout, .embed:
            let tag = kind == .layout ? "layout" : "embed"
            guard arguments.count == 1 else {
                return Normalized(name: nil, named: named, error:
                    "'\(tag)' takes one template name followed by named arguments")
            }
            return Normalized(name: nil, named: named, partial: arguments[0])
        }
    }

    private static func isIdentifier(_ name: String) -> Bool {
        guard let first = name.utf8.first, (97...122).contains(first) || (65...90).contains(first) || first == 95
        else { return false }
        return name.utf8.allSatisfy {
            (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45
        }
    }

    private static func failure(_ message: String, _ tag: CustomTagNode) -> LiquidError {
        .syntax(message: message, line: tag.location?.line, column: nil)
    }

    private static func layoutTag(_ node: ASTNode) -> CustomTagNode? {
        if case .customTag(let tag) = node, tag.definition.builtin != nil { return tag }
        return nil
    }

    /// Restructures a parsed template of a profile with `layouts`.
    static func assemble(_ ast: ASTNode, limits: LiquidLimits) throws -> ASTNode {
        guard case .template(var nodes) = ast else { return ast }
        var checker = Checker(limits: limits)
        let layoutIndices = nodes.indices.filter { layoutTag(nodes[$0])?.definition.builtin == .layout }
        if layoutIndices.count > 1, let second = layoutTag(nodes[layoutIndices[1]]) {
            throw failure("A template can have only one 'layout' tag", second)
        }
        if let index = layoutIndices.first, let tag = layoutTag(nodes[index]) {
            if let error = tag.layoutError { throw failure(error, tag) }
            for node in nodes[..<index] {
                if let block = layoutTag(node), block.definition.builtin == .block, !block.markup.isEmpty {
                    throw failure("'layout' must come before the first block", tag)
                }
            }
            nodes.remove(at: index)
            var fills: Set<String>? = []
            try checker.walk(nodes, fills: &fills, fillContext: "the page", inControl: false, depth: 1)
            // The initializer normalizes again: the name goes back in as the argument.
            let page = CustomTagNode(definition: tag.definition, markup: tag.markup,
                                     arguments: tag.partial.map { [$0] } ?? [],
                                     namedArguments: tag.namedArguments,
                                     body: nodes, location: tag.location)
            return .template([.customTag(page)])
        }
        var none: Set<String>? = nil
        try checker.walk(nodes, fills: &none, fillContext: "", inControl: false, depth: 1)
        return ast
    }

    private struct Checker {
        let limits: LiquidLimits
        var templateBlocks: Set<String> = []

        mutating func walk(_ nodes: [ASTNode], fills: inout Set<String>?, fillContext: String,
                           inControl: Bool, depth: Int) throws {
            guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            for node in nodes {
                try Task.checkCancellation()
                guard case .customTag(let tag) = node else {
                    if case .liquid(let body) = node {
                        try walk(body, fills: &fills, fillContext: fillContext, inControl: inControl, depth: depth + 1)
                    } else {
                        try walk(node.children, fills: &fills, fillContext: fillContext, inControl: true, depth: depth + 1)
                    }
                    continue
                }
                if let error = tag.layoutError { throw failure(error, tag) }
                switch tag.definition.builtin {
                case .layout?:
                    throw failure("'layout' must be a top-level tag of the template", tag)
                case .block?:
                    let name = tag.markup
                    if fills != nil, !name.isEmpty {
                        if inControl {
                            throw failure("Block '\(name)' fills a block and must be at the top level of \(fillContext)", tag)
                        }
                        guard fills!.insert(name).inserted else {
                            throw failure("Block '\(name)' is filled twice in \(fillContext)", tag)
                        }
                    }
                    if !name.isEmpty, fillContext != "the embed body" || fills == nil {
                        guard templateBlocks.insert(name).inserted else {
                            throw failure("Block '\(name)' is defined twice", tag)
                        }
                    }
                    var none: Set<String>? = nil
                    try walk(tag.body ?? [], fills: &none, fillContext: "", inControl: false, depth: depth + 1)
                case .embed?:
                    var slotFills: Set<String>? = []
                    try walk(tag.body ?? [], fills: &slotFills, fillContext: "the embed body", inControl: false,
                             depth: depth + 1)
                case .part?, nil:
                    try walk(tag.body ?? [], fills: &fills, fillContext: fillContext, inControl: true, depth: depth + 1)
                }
            }
        }
    }
}
