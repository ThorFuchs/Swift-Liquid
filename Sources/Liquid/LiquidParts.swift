// SPDX-License-Identifier: Apache-2.0
//
// The opt-in `parts` profile: structured rendering (issue #104, ADR 0006). A
// `part` tag marks a named, ordered part of the output. The output itself does
// not change; a report that records parts also lists them. The tag is parsed
// like an application tag and rendered by the core (Rendering/Renderer+Layouts.swift).

extension LiquidExtensionProfile {
    static let partsName = "parts"

    /// Structured rendering: the `part` tag.
    ///
    /// `{% part 'subject' %}…{% endpart %}` or `{% part 'message', role: m.role %}…{% endpart %}`
    /// marks a part of the output. The name is an expression that gives a string; named
    /// arguments become attributes. The part's text stays in the output, so a template
    /// renders to the same string with or without the tags. A report rendered with
    /// ``LiquidReportOptions/recordParts`` also lists the parts in
    /// ``LiquidRenderReport/parts``, in output order.
    ///
    /// A part's text is exactly what it adds to the output, so a part may not render
    /// inside `capture`, `ifchanged`, the body of an application tag, or content that is
    /// passed on as `{{ block.super }}`.
    ///
    /// Combine it with other profiles, such as `try .combining([.parts, .layouts])`.
    /// Templates and the partials and layouts they use must all be parsed with a
    /// profile that contains it. See Documentation/Parts.md.
    public static let parts: LiquidExtensionProfile = {
        var definition = LiquidTagDefinition(name: "part", markup: .arguments, body: .liquid) { _ in "" }
        definition.builtin = .part
        return LiquidExtensionProfile(builtInComponent: Component(
            name: partsName, filters: [:], replacedStandardFilters: [],
            tags: [ScalarKey("part"): definition]))
    }()
}

/// Bounds for recording the parts of one report render.
public struct LiquidPartRecording: Sendable, Equatable {
    /// The most parts one render may record; more fail the render with a limit error.
    public let maxParts: Int

    /// Creates part-recording bounds.
    /// - Parameter maxParts: The most parts one render may record; at least 0.
    public init(maxParts: Int = 10_000) {
        self.maxParts = max(0, maxParts)
    }
}

/// One named part of a report render's output.
public struct LiquidPart: Sendable, Equatable {
    /// The evaluated name.
    public let name: String
    /// The evaluated named arguments of the `part` tag, in written order.
    public let attributes: LiquidObject
    /// Exactly the bytes this part added to the output, including nested parts.
    public let text: String
    /// The index of the enclosing part in ``LiquidRenderReport/parts``, if any.
    public let parent: Int?
    /// The `part` tag's block in its template, when established.
    public let source: LiquidSourceRange?
    /// The `include` and `render` call sites from the root template inward.
    public let includeStack: [LiquidSourceRange]

    /// Creates a part, for tests and adapters.
    /// - Parameters:
    ///   - name: The part name.
    ///   - attributes: The part attributes.
    ///   - text: The part text.
    ///   - parent: The index of the enclosing part.
    ///   - source: The `part` tag's block.
    ///   - includeStack: The partial call sites from the root inward.
    public init(name: String, attributes: LiquidObject = [:], text: String, parent: Int? = nil,
                source: LiquidSourceRange? = nil, includeStack: [LiquidSourceRange] = []) {
        self.name = name
        self.attributes = attributes
        self.text = text
        self.parent = parent
        self.source = source
        self.includeStack = includeStack
    }
}

/// Parse-time rules for the `part` tag.
internal enum PartAssembly {
    /// Normalizes `part` markup: one name expression, then named attributes.
    static func normalizationError(arguments: [LiquidExpression]) -> String? {
        arguments.count == 1 ? nil : "'part' takes one name followed by named arguments, such as {% part 'subject' %}"
    }

    /// Rejects parts written directly inside constructs whose output is not passed
    /// on unchanged: `capture`, `ifchanged` and application tags.
    static func check(_ ast: ASTNode, limits: LiquidLimits) throws {
        try walk(ast.children, barrier: nil, depth: 1, limits: limits)
    }

    private static func walk(_ nodes: [ASTNode], barrier: String?, depth: Int, limits: LiquidLimits) throws {
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        for node in nodes {
            try Task.checkCancellation()
            switch node {
            case .capture(_, let body, _):
                try walk(body, barrier: "capture", depth: depth + 1, limits: limits)
            case .ifchanged(let body):
                try walk(body, barrier: "ifchanged", depth: depth + 1, limits: limits)
            case .customTag(let tag):
                if tag.definition.builtin == .part {
                    if let error = tag.layoutError {
                        throw LiquidError.syntax(message: error, line: tag.location?.line, column: nil)
                    }
                    if let barrier {
                        throw LiquidError.syntax(message: "A 'part' cannot be inside '\(barrier)'",
                                                 line: tag.location?.line, column: nil)
                    }
                }
                let inner = tag.definition.builtin == nil ? "\(tag.definition.name)" : barrier
                try walk(tag.body ?? [], barrier: inner, depth: depth + 1, limits: limits)
            default:
                try walk(node.children, barrier: barrier, depth: depth + 1, limits: limits)
            }
        }
    }
}

/// Records the parts of one report render, in output order.
///
/// Parts are appended when they open, so the list is in start order and a part's
/// parent always comes before it. Content that the layouts profile renders before
/// it is placed (a page's loose content, an embed body) is detached with its parts
/// and spliced in again where the content lands.
internal final class PartRecorder {
    struct Entry {
        var name: String
        var attributes: LiquidObject
        var text: String
        var parent: Int?
        var source: LiquidSourceRange?
        var includeStack: [LiquidSourceRange]
    }

    let options: LiquidPartRecording
    private(set) var entries: [Entry] = []
    private var open: [Int] = []

    init(_ options: LiquidPartRecording) { self.options = options }

    var mark: Int { entries.count }

    func begin(name: String, attributes: LiquidObject, source: LiquidSourceRange?,
               includeStack: [LiquidSourceRange]) throws -> Int {
        guard entries.count < options.maxParts else { throw LiquidError.limitExceeded("parts") }
        entries.append(Entry(name: name, attributes: attributes, text: "", parent: open.last,
                             source: source, includeStack: includeStack))
        open.append(entries.count - 1)
        return entries.count - 1
    }

    func end(_ index: Int, text: String) {
        entries[index].text = text
        if open.last == index { open.removeLast() }
    }

    /// Removes the parts recorded since `mark`, which have all ended. Parents
    /// outside the detached run become nil; inside it they count from its start.
    func detach(from mark: Int?) -> [Entry] {
        guard let mark, mark < entries.count else { return [] }
        var detached = Array(entries[mark...])
        entries.removeSubrange(mark...)
        for i in detached.indices {
            if let parent = detached[i].parent { detached[i].parent = parent >= mark ? parent - mark : nil }
        }
        return detached
    }

    /// Appends detached parts where their content lands, under the innermost open part.
    func splice(_ detached: [Entry]) throws {
        guard !detached.isEmpty else { return }
        guard entries.count + detached.count <= options.maxParts else { throw LiquidError.limitExceeded("parts") }
        let base = entries.count
        for var entry in detached {
            entry.parent = entry.parent.map { $0 + base } ?? open.last
            entries.append(entry)
        }
    }

    var parts: [LiquidPart] {
        entries.map {
            LiquidPart(name: $0.name, attributes: $0.attributes, text: $0.text, parent: $0.parent,
                       source: $0.source, includeStack: $0.includeStack)
        }
    }
}

// MARK: - Recording (async path only; outside Rendering so no synchronous copy is generated)

extension Renderer {
    func renderRecordedPart(_ tag: CustomTagNode, _ recorder: PartRecorder) async throws -> String {
        guard let expression = tag.arguments.first else {
            throw RenderError.tagError("part", underlying: "the part name is missing")
        }
        guard let name = systemPrimary(try await evaluateExpression(expression)).stringValue else {
            throw RenderError.tagError("part", underlying: "the part name is not a string")
        }
        var incoming = FilterValueBridge(budget: budget, allowSystemValues: systemContextEnabled)
        var attributes: [LiquidObject.Entry] = []
        for argument in tag.namedArguments {
            try incoming.key(argument.name)
            attributes.append(.init(argument.name, try incoming.read(try await evaluateFilterArgumentFast(argument.value))))
        }
        let source = tag.location.flatMap { location in
            location.span.range.map { LiquidSourceRange(template: currentOriginTemplate, utf8: $0) }
        }
        let index = try recorder.begin(name: name, attributes: LiquidObject(attributes), source: source,
                                       includeStack: origins?.callSites ?? [])
        let text = try await renderNodeListFast(tag.body ?? [])
        recorder.end(index, text: text)
        return text
    }
}
