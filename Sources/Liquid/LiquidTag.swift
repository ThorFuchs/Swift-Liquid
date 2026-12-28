// SPDX-License-Identifier: Apache-2.0
//
// Application-defined tags (ADR 0004, issue #86).

/// How the core parses the markup after a custom tag's name.
@nonexhaustive public enum LiquidTagMarkup: Sendable, Hashable {
    /// No markup; anything after the name is a syntax error.
    case none
    /// Filter-style arguments: positional expressions, then `name: value` pairs,
    /// as in `{% card product, size: 2 %}`.
    case arguments
    /// A partial reference, then `name=value` parameters, as in Jekyll's
    /// `{% include note.html title="Hi" %}`. The reference is a bare path, a quoted
    /// string or one `{{ expression }}`; values are quoted strings or expressions.
    case partialReference
    /// Unparsed text. Inspection reports such tags in `hasOpaqueTags`.
    case raw
}

/// How the core treats a block tag's body.
@nonexhaustive public enum LiquidTagBody: Sendable, Hashable {
    /// Liquid, parsed with the template's syntax mode and profile.
    case liquid
    /// Text up to the closing tag, not parsed as Liquid. It must still be
    /// lexically well formed (balanced `{{ }}` and `{% %}` delimiters).
    case raw
}

/// How a partial rendered by a custom tag sees variables.
@nonexhaustive public enum LiquidPartialScope: Sendable, Hashable {
    /// Like `render`: only the assigned variables are visible, and nothing leaks out.
    case isolated
    /// Like the standard `include`: the partial sees the scope, and its `assign`s
    /// stay visible after it.
    case shared
}

/// A custom tag that a profile adds; create it with ``LiquidTag``.
public struct LiquidTagDefinition: Sendable {
    /// The tag name as written in templates.
    public let name: String
    /// How the markup after the name is parsed.
    public let markup: LiquidTagMarkup
    /// The body treatment for a block tag; nil for an inline tag.
    public let body: LiquidTagBody?
    internal let render: nonisolated(nonsending) @Sendable (LiquidTagCall) async throws -> String
    /// Set for the core tags of the `layouts` and `parts` profiles, which the renderer runs itself.
    internal var builtin: CoreTagKind? = nil
}

/// Creates custom tag definitions for ``LiquidExtensionProfile``.
public enum LiquidTag {
    /// Creates an inline tag, such as `{% post_url 2024-01-01-hello %}`.
    /// - Parameters:
    ///   - name: Lowercase identifier; not a standard tag name and not starting with `end`.
    ///   - markup: How the markup after the name is parsed.
    ///   - render: Returns the tag output. Throw `LiquidTagFailure` for an explicitly
    ///     recoverable failure.
    /// - Returns: The tag definition.
    public static func inline(_ name: String, markup: LiquidTagMarkup = .none,
                              render: nonisolated(nonsending) @escaping @Sendable (LiquidTagCall) async throws -> String) -> LiquidTagDefinition {
        LiquidTagDefinition(name: name, markup: markup, body: nil, render: render)
    }

    /// Creates a block tag closed by `end` plus its name, such as
    /// `{% highlight swift %}…{% endhighlight %}`.
    /// - Parameters:
    ///   - name: Lowercase identifier; not a standard tag name and not starting with `end`.
    ///   - markup: How the markup after the name is parsed.
    ///   - body: Whether the body is Liquid or raw text.
    ///   - render: Returns the tag output; call `renderBody()` for a Liquid body.
    ///     Throw `LiquidTagFailure` for an explicitly recoverable failure.
    /// - Returns: The tag definition.
    public static func block(_ name: String, markup: LiquidTagMarkup = .none, body: LiquidTagBody = .liquid,
                             render: nonisolated(nonsending) @escaping @Sendable (LiquidTagCall) async throws -> String) -> LiquidTagDefinition {
        LiquidTagDefinition(name: name, markup: markup, body: body, render: render)
    }

    static let standardNames: Set<String> = [
        "assign", "break", "capture", "case", "comment", "continue", "cycle", "decrement", "doc", "echo",
        "else", "elsif", "elseif", "else_if", "empty", "for", "if", "ifchanged", "include", "increment",
        "liquid", "raw", "render", "tablerow", "unless", "when",
    ]

    static func validated(_ tags: [LiquidTagDefinition], replacing replaced: Set<String>) throws -> [ScalarKey: LiquidTagDefinition] {
        for name in replaced.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            guard name == "include" else {
                throw LiquidError.invalidValue("'\(name)' cannot be replaced; only 'include' can")
            }
            guard tags.contains(where: { $0.name == name && $0.body == nil }) else {
                throw LiquidError.invalidValue("Replaced standard tag '\(name)' has no inline replacement tag")
            }
        }
        var result: [ScalarKey: LiquidTagDefinition] = [:]
        for tag in tags {
            let bytes = Array(tag.name.utf8)
            guard let first = bytes.first, (97...122).contains(first) || first == 95, bytes.count <= 128,
                  bytes.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else {
                throw LiquidError.invalidValue("Invalid custom tag name '\(tag.name)'")
            }
            guard !tag.name.hasPrefix("end") else {
                throw LiquidError.invalidValue("Custom tag name '\(tag.name)' must not start with 'end'")
            }
            guard !standardNames.contains(tag.name) || replaced.contains(tag.name) else {
                throw LiquidError.invalidValue("Custom tag '\(tag.name)' conflicts with a standard tag")
            }
            guard result.updateValue(tag, forKey: ScalarKey(tag.name)) == nil else {
                throw LiquidError.invalidValue("Duplicate custom tag '\(tag.name)'")
            }
        }
        return result
    }
}

/// An application tag failure that explicit diagnostic rendering may recover.
public struct LiquidTagFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// The explanation included in the rendering error or recovered diagnostic.
    public let message: String
    /// Creates a recoverable tag failure.
    /// - Parameter message: The explanation.
    public init(_ message: String) { self.message = message }
    /// The explanation.
    public var description: String { message }
}

/// One invocation of a custom tag. Valid only during the call; not `Sendable`.
public final class LiquidTagCall {
    /// The tag name.
    public let name: String
    /// The markup after the name, without surrounding whitespace.
    public let markup: String
    /// Evaluated arguments for `.arguments`, or parameters for `.partialReference`.
    public let arguments: LiquidFilterArguments
    /// The evaluated partial reference for `.partialReference` markup.
    public let partialName: String?
    /// The body text of a `.raw` block tag.
    public let rawBody: String?
    /// Read-only access to the render: scope reads, expressions, template name.
    public let context: LiquidFilterContext

    private var renderer: Renderer?
    private let body: [ASTNode]?

    init(renderer: Renderer, name: String, markup: String, arguments: LiquidFilterArguments,
         partialName: String?, body: [ASTNode]?, rawBody: String?, context: LiquidFilterContext) {
        self.renderer = renderer
        self.name = name
        self.markup = markup
        self.arguments = arguments
        self.partialName = partialName
        self.body = body
        self.rawBody = rawBody
        self.context = context
    }

    func invalidate() {
        renderer = nil
        context.invalidate()
    }

    private func activeRenderer() throws -> Renderer {
        guard let renderer else {
            throw LiquidError.invalidValue("A tag call was used after its tag returned")
        }
        try Task.checkCancellation()
        return renderer
    }

    /// Renders the Liquid body in the current scope; empty for inline and raw-body tags.
    /// May be called more than once.
    /// - Returns: The rendered body.
    /// - Throws: Rendering, limit and cancellation errors.
    nonisolated(nonsending) public func renderBody() async throws -> String {
        let renderer = try activeRenderer()
        guard let body else { return "" }
        return try await renderer.renderCustomTagBody(body)
    }

    /// Renders a partial through the render's template source or registry.
    /// - Parameters:
    ///   - name: The partial name, as `include` or `render` would look it up.
    ///   - assigning: Variables set for the partial, such as `["include": params]`.
    ///   - scope: `.isolated` like `render`, or `.shared` like the standard `include`.
    /// - Returns: The rendered partial.
    /// - Throws: Missing partials, rendering, limit and cancellation errors.
    public func renderPartial(_ name: String, assigning: LiquidObject = [:],
                              scope: LiquidPartialScope = .isolated) async throws -> String {
        let renderer = try activeRenderer()
        return try await renderer.renderCustomTagPartial(name, assigning: assigning, scope: scope)
    }
}

@available(*, unavailable)
extension LiquidTagCall: Sendable {}
