// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: standard syntax only; authoring and legacy nodes removed.

// An immutable parsed-site identity. Counters live in RenderingContext, never here.
internal final class CycleSiteIdentity: Sendable {
    let span: SourceSpan
    init(span: SourceSpan = .unknown) { self.span = span }
}

/// Half-open UTF-8 byte range of a construct in its own template source.
/// Positional metadata only: rendering reads it solely when a report records
/// output origins, so it never changes output.
internal struct SourceSpan: Sendable, Equatable {
    let lowerBound: UInt32
    let upperBound: UInt32

    static let unknown = SourceSpan(lowerBound: .max, upperBound: .max)

    private init(lowerBound: UInt32, upperBound: UInt32) {
        self.lowerBound = lowerBound
        self.upperBound = upperBound
    }

    init(_ range: Range<Int>) {
        // UInt32(exactly:) keeps this valid where Int is 32 bits wide (WASI).
        guard let lower = UInt32(exactly: range.lowerBound), let upper = UInt32(exactly: range.upperBound),
              upper < .max else { self = .unknown; return }
        self.init(lowerBound: lower, upperBound: upper)
    }

    var range: Range<Int>? {
        guard lowerBound != .max, let lower = Int(exactly: lowerBound), let upper = Int(exactly: upperBound) else { return nil }
        return lower..<upper
    }
}

internal indirect enum ASTNode: Sendable {
    case template([ASTNode])
    case text(InlineString, SourceSpan = .unknown)
    case output(LiquidExpression, location: RenderLocation? = nil)
    case `if`(condition: LiquidExpression, then: [ASTNode], elsif: [(LiquidExpression, [ASTNode], SourceSpan)], else: [ASTNode]?, location: RenderLocation? = nil)
    case unless(condition: LiquidExpression, then: [ASTNode], else: [ASTNode]?, location: RenderLocation? = nil)
    case `case`(value: LiquidExpression, branches: [CaseBranch], span: SourceSpan = .unknown)
    case `for`(variable: InlineString, in: LiquidExpression, body: [ASTNode], empty: [ASTNode]?, params: ForParams)
    case tablerow(variable: InlineString, in: LiquidExpression, body: [ASTNode], params: TableRowParams)
    case cycle(group: LiquidExpression?, items: [LiquidExpression], site: CycleSiteIdentity)
    case assign(variable: InlineString, value: LiquidExpression, location: RenderLocation? = nil)
    case capture(variable: InlineString, body: [ASTNode], span: SourceSpan = .unknown)
    case increment(name: InlineString, span: SourceSpan = .unknown)
    case decrement(name: InlineString, span: SourceSpan = .unknown)
    case include(template: InlineString, reference: LiquidExpression, with: PartialBindings?, as: InlineString?, isRender: Bool = false, location: RenderLocation? = nil)
    case comment
    case raw(InlineString, SourceSpan = .unknown)
    case liquid(body: [ASTNode])
    case echo(expression: LiquidExpression, location: RenderLocation? = nil)
    case `break`
    case `continue`
    case ifchanged([ASTNode])
    case customTag(CustomTagNode)

    var children: [ASTNode] {
        switch self {
        case .template(let nodes), .liquid(let nodes), .ifchanged(let nodes): return nodes
        case .if(_, let body, let branches, let fallback, _): return body + branches.flatMap { $0.1 } + (fallback ?? [])
        case .unless(_, let body, let fallback, _): return body + (fallback ?? [])
        case .case(_, let branches, _): return branches.flatMap(\.body)
        case .for(_, _, let body, let fallback, _): return body + (fallback ?? [])
        case .tablerow(_, _, let body, _), .capture(_, let body, _): return body
        case .customTag(let tag): return tag.body ?? []
        default: return []
        }
    }

    var expressions: [LiquidExpression] {
        switch self {
        case .output(let value, _), .echo(let value, _), .assign(_, let value, _): return [value]
        case .if(let condition, _, let branches, _, _): return [condition] + branches.map { $0.0 }
        case .unless(let condition, _, _, _): return [condition]
        case .case(let value, let branches, _): return [value] + branches.compactMap(\.expression)
        case .for(_, let value, _, _, let params): return [value] + [params.limitExpression, params.offsetExpression].compactMap { $0 }
        case .tablerow(_, let value, _, let params): return [value] + [params.cols, params.limit, params.offset].compactMap { $0 }
        case .cycle(let group, let values, _): return values + (group.map { [$0] } ?? [])
        case .include(_, let reference, let values, _, _, _):
            return [reference] + (values.map { Array($0.storage.values) + [$0.withExpression, $0.forExpression].compactMap { $0 } } ?? [])
        case .customTag(let tag): return tag.expressions
        default: return []
        }
    }
}

// Preserve source order as well as the previous dictionary representation:
// the exact registry keeps its existing binding behavior.
internal struct PartialBindings: Sendable, ExpressibleByDictionaryLiteral {
    private(set) var storage: [String: LiquidExpression] = [:]
    private(set) var order: [String] = []
    var withExpression: LiquidExpression?
    var forExpression: LiquidExpression?
    var count: Int { storage.count }
    var isEmpty: Bool { storage.isEmpty && withExpression == nil && forExpression == nil }
    init() {}
    init(dictionaryLiteral elements: (String, LiquidExpression)...) {
        for (name, expression) in elements { self[name] = expression }
    }
    mutating func reserveCapacity(_ capacity: Int) { storage.reserveCapacity(capacity); order.reserveCapacity(capacity) }
    subscript(_ name: String) -> LiquidExpression? {
        get { storage[name] }
        set {
            if let newValue {
                if storage[name] == nil { order.append(name) }
                storage[name] = newValue
            } else {
                storage.removeValue(forKey: name)
                order.removeAll { $0 == name }
            }
        }
    }
}

// Control-flow identity cannot collide with any legal when expression value.
internal enum CaseBranch: Sendable {
    case when(LiquidExpression, [ASTNode], SourceSpan = .unknown)
    case otherwise([ASTNode])

    var body: [ASTNode] {
        switch self {
        case .when(_, let nodes, _), .otherwise(let nodes): return nodes
        }
    }

    var expression: LiquidExpression? {
        if case .when(let expression, _, _) = self { return expression }
        return nil
    }
}

internal struct ForParams: Sendable, Equatable {
    internal let renderLocation: RenderLocation?
    internal let limit: Int?

    internal let offset: Int?

    internal let offsetContinue: Bool

    internal let reversed: Bool

    internal let condition: LiquidExpression?

    internal let recursive: Bool

    internal let limitExpression: LiquidExpression?

    internal let offsetExpression: LiquidExpression?

    internal let staticBodySegment: InlineString?

    internal let renderPlan: LoopBodyRenderPlan?

    /// Whether the body reads `forloop`, recorded once the body is parsed.
    internal var bodyUsesLoopObject: Bool?

    internal init(
        limit: Int? = nil,
        offset: Int? = nil,
        offsetContinue: Bool = false,
        reversed: Bool = false,
        condition: LiquidExpression? = nil,
        recursive: Bool = false,
        limitExpression: LiquidExpression? = nil,
        offsetExpression: LiquidExpression? = nil,
        renderLocation: RenderLocation? = nil
    ) {
        self.renderLocation = renderLocation
        self.limit = limit
        self.offset = offset
        self.offsetContinue = offsetContinue
        self.reversed = reversed
        self.condition = condition
        self.recursive = recursive
        self.limitExpression = limitExpression
        self.offsetExpression = offsetExpression
        self.staticBodySegment = nil
        self.renderPlan = nil
    }

    internal init(
        limit: Int? = nil,
        offset: Int? = nil,
        offsetContinue: Bool = false,
        reversed: Bool = false,
        condition: LiquidExpression? = nil,
        recursive: Bool = false,
        limitExpression: LiquidExpression? = nil,
        offsetExpression: LiquidExpression? = nil,
        staticBodySegment: InlineString? = nil,
        renderPlan: LoopBodyRenderPlan? = nil,
        renderLocation: RenderLocation? = nil
    ) {
        self.renderLocation = renderLocation
        self.limit = limit
        self.offset = offset
        self.offsetContinue = offsetContinue
        self.reversed = reversed
        self.condition = condition
        self.recursive = recursive
        self.limitExpression = limitExpression
        self.offsetExpression = offsetExpression
        self.staticBodySegment = staticBodySegment
        self.renderPlan = renderPlan
    }
}

internal struct TableRowParams: Sendable, Equatable {
    internal let cols: LiquidExpression?

    internal let limit: LiquidExpression?

    internal let offset: LiquidExpression?

    internal let staticBodySegment: InlineString?

    internal let renderPlan: LoopBodyRenderPlan?

    /// Whether the body reads `tablerowloop`, recorded once the body is parsed.
    internal var bodyUsesLoopObject: Bool?
    /// The opening tag's bytes.
    internal var span: SourceSpan = .unknown

    internal init(cols: LiquidExpression? = nil, limit: LiquidExpression? = nil, offset: LiquidExpression? = nil) {
        self.cols = cols
        self.limit = limit
        self.offset = offset
        self.staticBodySegment = nil
        self.renderPlan = nil
    }

    internal init(
        cols: LiquidExpression? = nil,
        limit: LiquidExpression? = nil,
        offset: LiquidExpression? = nil,
        staticBodySegment: InlineString? = nil,
        renderPlan: LoopBodyRenderPlan? = nil
    ) {
        self.cols = cols
        self.limit = limit
        self.offset = offset
        self.staticBodySegment = staticBodySegment
        self.renderPlan = renderPlan
    }
}

internal enum LoopBodyRenderPlan: Sendable, Equatable {
    case single(
        prefix: InlineString,
        expression: LiquidExpression,
        suffix: InlineString
    )
    case double(
        prefix: InlineString,
        first: LiquidExpression,
        middle: InlineString,
        second: LiquidExpression,
        suffix: InlineString
    )

    internal var staticUTF8Count: Int {
        switch self {
        case .single(let prefix, _, let suffix):
            return prefix.utf8Count + suffix.utf8Count
        case .double(let prefix, _, let middle, _, let suffix):
            return prefix.utf8Count + middle.utf8Count + suffix.utf8Count
        }
    }
}


internal struct RenderLocation: Sendable, Equatable {
    let line: Int
    let suppressErrorText: Bool
    let hasOriginalSource: Bool
    /// The construct's bytes in its own source (the tag, or a whole block).
    let span: SourceSpan

    init(line: Int, suppressErrorText: Bool, hasOriginalSource: Bool, span: SourceSpan = .unknown) {
        self.line = line
        self.suppressErrorText = suppressErrorText
        self.hasOriginalSource = hasOriginalSource
        self.span = span
    }
}

extension ASTNode {
    var renderLocation: RenderLocation? {
        switch self {
        case .output(_, let location), .echo(_, let location), .assign(_, _, let location), .if(_, _, _, _, let location), .unless(_, _, _, let location): return location
        case .for(_, _, _, _, let params): return params.renderLocation
        case .customTag(let tag): return tag.location
        default: return nil
        }
    }
}

/// A parsed application tag (ADR 0004). Immutable; the definition carries the callback.
internal final class CustomTagNode: Sendable {
    let definition: LiquidTagDefinition
    let markup: String
    let arguments: [LiquidExpression]
    let namedArguments: [(name: String, value: LiquidExpression)]
    /// The partial reference of `.partialReference` markup.
    let partial: LiquidExpression?
    /// A partial reference with `{{ }}` interpolation, as text and output nodes.
    let partialTemplate: [ASTNode]?
    let body: [ASTNode]?
    let rawBody: String?
    let location: RenderLocation?

    init(definition: LiquidTagDefinition, markup: String, arguments: [LiquidExpression] = [],
         namedArguments: [(name: String, value: LiquidExpression)] = [], partial: LiquidExpression? = nil,
         partialTemplate: [ASTNode]? = nil, body: [ASTNode]? = nil, rawBody: String? = nil, location: RenderLocation? = nil) {
        self.definition = definition
        self.partialTemplate = partialTemplate
        self.body = body
        self.rawBody = rawBody
        self.location = location
        if definition.builtin == .part {
            // `part` keeps its name expression as the only positional argument.
            self.markup = markup
            self.arguments = arguments
            self.namedArguments = namedArguments
            self.partial = nil
            self.layoutError = PartAssembly.normalizationError(arguments: arguments)
        } else if let kind = definition.builtin {
            // Core layout tags keep their name in `markup` (blocks) or `partial`
            // (layouts, embeds); `LayoutAssembly` reports `layoutError`.
            let normalized = LayoutAssembly.normalize(kind, arguments: arguments, named: namedArguments)
            self.markup = normalized.name ?? markup
            self.arguments = []
            self.namedArguments = normalized.named
            self.partial = normalized.partial
            self.layoutError = normalized.error
        } else {
            self.markup = markup
            self.arguments = arguments
            self.namedArguments = namedArguments
            self.partial = partial
            self.layoutError = nil
        }
    }

    /// A markup error of a core layout tag, thrown after assembly.
    let layoutError: String?

    var expressions: [LiquidExpression] {
        arguments + namedArguments.map(\.value) + (partial.map { [$0] } ?? [])
            + (partialTemplate ?? []).flatMap(\.expressions)
    }
}
