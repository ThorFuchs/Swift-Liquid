// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Every field read of one parsed template, with its path, source range and
/// binding, plus the local bindings and partial calls that give reads meaning.
///
/// Field-read inspection is syntactic: it never evaluates an expression, loads a
/// partial, accesses a context or invokes a callback. It does not follow partials.
public struct LiquidFieldReadInspection: Sendable, Equatable {
    /// Reads in source order.
    public let reads: [LiquidFieldRead]
    /// `assign`, `capture`, `for`, `tablerow`, `increment` and `decrement` definitions, in source order.
    public let bindings: [LiquidLocalBinding]
    /// `render`, `include`, `layout` and `embed` calls, in source order.
    /// Layout and embed calls appear only for templates with the `layouts` profile.
    public let partialCalls: [LiquidPartialCall]

    /// The `layout` and `embed` calls of ``partialCalls``, in the 4.3 form.
    @available(*, deprecated, message: "Read partialCalls; layout and embed calls have kind .layout and .embed")
    public var layoutCalls: [LiquidLayoutCall] {
        partialCalls.compactMap { call in
            let kind: LiquidLayoutCall.Kind
            switch call.kind {
            case .layout: kind = .layout
            case .embed: kind = .embed
            default: return nil
            }
            return LiquidLayoutCall(kind: kind, name: call.name, range: call.range, arguments: call.arguments,
                                    filledSlots: call.filledSlots)
        }
    }
}

/// One place where an expression takes a value from a name.
public struct LiquidFieldRead: Sendable, Hashable {
    /// Where the root name comes from at this point of the template.
    @nonexhaustive public enum Binding: Sendable, Hashable {
        /// Not assigned before this read on any path: a context value or host object.
        case input
        /// Assigned before this read on every path. Several indices when different
        /// branches assign it; each index points into ``LiquidFieldReadInspection/bindings``.
        case local(bindingIndices: [Int])
        /// Assigned before this read on some paths only; otherwise an input.
        case maybeLocal(bindingIndices: [Int])
        /// The variable of an enclosing `for` or `tablerow`.
        case loopVariable(bindingIndex: Int)
        /// `forloop` or `tablerowloop` inside a loop body.
        case loopObject
    }

    /// The syntactic position of the read.
    @nonexhaustive public enum Role: Sendable, Hashable {
        /// Printed by `{{ }}` or `echo`, including the output's filter input.
        case output
        /// An `if`, `elsif`, `unless`, `case` or `when` condition.
        case condition
        /// A filter argument, such as `page.suffix` in `append: page.suffix`.
        case filterArgument
        /// The collection a `for` or `tablerow` loop iterates.
        case loopCollection
        /// A loop's `limit`, `offset`, `cols` or range bound.
        case loopBound
        /// The value of an `assign`.
        case assignedValue
        /// The expression naming a dynamic partial.
        case partialName
        /// A value passed to a partial with `with`, `for` or `name: value`.
        case partialArgument
        /// A bracket key expression, such as `key` in `post[key]`.
        case dynamicKey
        /// Any other position, such as `cycle` values.
        case other
    }

    /// The path as written; bracket expressions are ``LiquidFieldPath/Step/dynamic``.
    public let path: LiquidFieldPath
    /// The whole read, such as `post.author.name`; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// The root name only, such as `post`; nil when it could not be located.
    public let rootRange: LiquidSourceRange?
    /// Where the root name comes from.
    public let binding: Binding
    /// The syntactic position of the read.
    public let role: Role
}

/// Where a bound or passed value comes from, before any filters.
@nonexhaustive public enum LiquidValueSource: Sendable, Equatable {
    /// A field path, such as `site.posts` or `entry.author`.
    case path(LiquidFieldPath)
    /// A literal: string, number, boolean or nil.
    case literal(LiquidValue)
    /// An operator, range or other composite expression.
    case expression
}

/// A named filter argument.
public struct LiquidNamedArgument: Sendable, Equatable {
    /// The argument name.
    public let name: String
    /// Where the argument value comes from.
    public let value: LiquidValueSource
    /// Creates a named argument.
    /// - Parameters:
    ///   - name: The argument name.
    ///   - value: Where the argument value comes from.
    public init(name: String, value: LiquidValueSource) { self.name = name; self.value = value }
}

/// One filter of a filter chain, with its fixed arguments.
public struct LiquidFilterStep: Sendable, Equatable {
    /// The filter name as written.
    public let name: String
    /// Positional arguments in order: literals as `.literal`, paths as `.path`.
    public let positional: [LiquidValueSource]
    /// Named arguments in source order.
    public let named: [LiquidNamedArgument]
    /// Creates a filter step.
    /// - Parameters:
    ///   - name: The filter name.
    ///   - positional: Positional arguments in order.
    ///   - named: Named arguments in source order.
    public init(name: String, positional: [LiquidValueSource] = [], named: [LiquidNamedArgument] = []) {
        self.name = name; self.positional = positional; self.named = named
    }
}

/// A local name defined by the template.
public struct LiquidLocalBinding: Sendable, Equatable {
    /// The tag that binds the name.
    @nonexhaustive public enum Kind: Sendable, Hashable {
        /// `assign`.
        case assign
        /// `capture`.
        case capture
        /// A `for` loop variable.
        case forLoop
        /// A `tablerow` loop variable.
        case tablerow
        /// An `increment` or `decrement` counter.
        case counter
    }
    /// The name being defined.
    public let name: String
    /// The tag that binds the name.
    public let kind: Kind
    /// The defining tag; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// `assign` value or loop collection before filters; nil for `capture` and counters.
    public let value: LiquidValueSource?
    /// The filter chain applied to ``value``, in order.
    public let filters: [LiquidFilterStep]
    /// Every path read by the defining expression, including filter arguments.
    public let sources: [LiquidFieldPath]
    /// Index in ``LiquidFieldReadInspection/reads`` of the read of ``value``
    /// when it is a path; nil otherwise.
    public let valueRead: Int?
}

/// A value passed to a partial, and the name it has there.
public struct LiquidPartialArgument: Sendable, Equatable {
    /// The name under which the value is visible inside the partial.
    public let name: String
    /// Where the passed value comes from, before filters.
    public let value: LiquidValueSource
    /// Filters applied to the value, in order.
    public let filters: [LiquidFilterStep]
    /// Index in ``LiquidFieldReadInspection/reads`` of the read of ``value``
    /// when it is a path; nil otherwise.
    public let valueRead: Int?
    /// Creates a partial argument.
    /// - Parameters:
    ///   - name: The parameter name inside the partial.
    ///   - value: Where the passed value comes from, before filters.
    ///   - filters: Filters applied to the value, in order.
    ///   - valueRead: Index into ``LiquidFieldReadInspection/reads`` of the value's read, if any.
    public init(name: String, value: LiquidValueSource, filters: [LiquidFilterStep] = [], valueRead: Int? = nil) {
        self.name = name; self.value = value; self.filters = filters; self.valueRead = valueRead
    }
}

/// One `render`, `include`, `layout` or `embed` call.
public struct LiquidPartialCall: Sendable, Equatable {
    /// The tag that calls the partial.
    @nonexhaustive public enum Kind: Sendable, Hashable {
        /// `render`: isolated scope.
        case render
        /// `include`: shares the caller's scope.
        case include
        /// `layout` of the `layouts` profile: the layout also sees the page's variables.
        case layout
        /// `embed` of the `layouts` profile: isolated scope, like `render`.
        case embed
    }
    /// How the partial is named.
    @nonexhaustive public enum Name: Sendable, Equatable {
        /// A quoted name, such as `'card'`.
        case literal(String)
        /// A name computed by an expression.
        case dynamic(LiquidValueSource)
    }
    /// The tag that calls the partial.
    public let kind: Kind
    /// How the partial is named.
    public let name: Name
    /// The call tag; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// Named arguments (`name: author.name`) in source order.
    public let arguments: [LiquidPartialArgument]
    /// `with value as alias`; the name is the alias or the partial's base name.
    public let with: LiquidPartialArgument?
    /// `for values as alias`: the partial runs once per element under that name.
    public let `for`: LiquidPartialArgument?
    /// Names of the blocks a `layout` or `embed` call fills, in source order: the
    /// page's top-level blocks for `layout`, the embed body's top-level blocks for
    /// `embed`. Content outside named blocks is not listed. Empty for `render` and
    /// `include`.
    public let filledSlots: [String]
}

/// One `layout` or `embed` call of the `layouts` profile, as 4.3 listed it.
@available(*, deprecated, message: "Read LiquidPartialCall with kind .layout or .embed")
public struct LiquidLayoutCall: Sendable, Equatable {
    /// The tag that calls the template. New kinds may follow in a minor release,
    /// so a `switch` over it needs `@unknown default:`.
    @nonexhaustive
    public enum Kind: Sendable, Hashable {
        /// `layout`: the layout also sees the page's variables.
        case layout
        /// `embed`: isolated scope, like `render`.
        case embed
    }
    /// The tag that calls the template.
    public let kind: Kind
    /// How the template is named.
    public let name: LiquidPartialCall.Name
    /// The call tag; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// Named arguments (`title: page.title`) in source order.
    public let arguments: [LiquidPartialArgument]
    /// Names of the blocks the call fills, in source order: the page's top-level
    /// blocks for `layout`, the embed body's top-level blocks for `embed`.
    /// Content outside named blocks is not listed.
    public let filledSlots: [String]
}

extension LiquidEngine {
    /// Reports every field read of a parsed template with its path, UTF-8 source
    /// range and binding, without rendering. The template keeps its parser mode.
    /// - Parameter template: A parsed template.
    /// - Returns: Reads in source order, local bindings and partial calls.
    public func inspectFieldReads(_ template: LiquidTemplate) throws -> LiquidFieldReadInspection {
        try limits.validate()
        guard template.source.utf8.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var analysis = FieldReadAnalysis(source: template.source, sourceID: .root, limits: limits)
        return try analysis.run(template.ast)
    }

    /// Parses a source with the given mode and reports its field reads.
    /// - Parameters:
    ///   - template: Template source.
    ///   - syntaxMode: Parser mode; `.lax` by default.
    /// - Returns: Reads in source order, local bindings and partial calls.
    public func inspectFieldReads(template: String, syntaxMode: LiquidSyntaxMode = .lax) throws -> LiquidFieldReadInspection {
        try inspectFieldReads(LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits))
    }
}

// MARK: - Analysis

internal struct FieldReadAnalysis {
    let source: String
    let sourceID: LiquidSourceID
    let limits: LiquidLimits

    private struct PendingRead {
        let path: LiquidFieldPath
        let binding: LiquidFieldRead.Binding
        let role: LiquidFieldRead.Role
        /// The bytes of the tag the read belongs to, recorded by the parser.
        let tag: Range<Int>?
    }

    private struct PendingBinding {
        let name: String
        let kind: LiquidLocalBinding.Kind
        let range: Range<Int>?
        let value: LiquidValueSource?
        let filters: [LiquidFilterStep]
        let sources: [LiquidFieldPath]
        let valueRead: Int?
    }

    private struct PendingArgument {
        let name: String
        let value: LiquidValueSource
        let filters: [LiquidFilterStep]
        let valueRead: Int?
        func resolved(_ index: (Int?) -> Int?) -> LiquidPartialArgument {
            LiquidPartialArgument(name: name, value: value, filters: filters, valueRead: index(valueRead))
        }
    }

    private struct PendingCall {
        let range: Range<Int>?
        let kind: LiquidPartialCall.Kind
        let name: LiquidPartialCall.Name
        let arguments: [PendingArgument]
        let with: PendingArgument?
        let forArgument: PendingArgument?
        var filledSlots: [String] = []
    }

    private struct State {
        var definite: [String: [Int]] = [:]
        var possible: [String: [Int]] = [:]
    }

    private var reads: [PendingRead] = []
    private var bindings: [PendingBinding] = []
    private var calls: [PendingCall] = []
    private var state = State()
    private var loopVariables: [(String, Int)] = []
    private var forDepth = 0
    private var tableDepth = 0
    private var collecting: [[LiquidFieldPath]] = []
    private var probing = false
    private var currentTag: Range<Int>?

    init(source: String, sourceID: LiquidSourceID, limits: LiquidLimits) {
        self.source = source
        self.sourceID = sourceID
        self.limits = limits
    }

    mutating func run(_ ast: ASTNode) throws -> LiquidFieldReadInspection {
        try walk(ast, depth: 0)
        let lexed = FieldReadLexer(source: source).scan()
        // Reads: the parser recorded the bytes of the tag that holds each
        // read, so a read is matched only to spellings inside that tag.
        // Content the parser discards has no node and claims nothing. A path
        // spelled a different number of times in the tag than it is read
        // stays unlocated rather than guessed.
        let starts = lexed.chains.map(\.range.lowerBound)
        var readsByTag: [Range<Int>: [Int]] = [:]
        for (position, read) in reads.enumerated() {
            if let tag = read.tag { readsByTag[tag, default: []].append(position) }
        }
        var matched = [Int?](repeating: nil, count: reads.count)
        for (tag, positions) in readsByTag {
            try Task.checkCancellation()
            var low = 0, high = starts.count
            while low < high { let middle = (low + high) / 2; if starts[middle] < tag.lowerBound { low = middle + 1 } else { high = middle } }
            var candidates: [Int] = []
            var index = low
            while index < starts.count, starts[index] < tag.upperBound {
                if lexed.chains[index].range.upperBound <= tag.upperBound { candidates.append(index) }
                index += 1
            }
            var byPath: [LiquidFieldPath: [Int]] = [:]
            for position in positions { byPath[reads[position].path, default: []].append(position) }
            for (path, group) in byPath {
                let sites = candidates.filter { lexed.chains[$0].path == path }
                guard sites.count == group.count else { continue }
                for (position, site) in zip(group, sites) { matched[position] = site }
            }
        }
        var located: [LiquidFieldRead] = []
        var order: [(Int, Int)] = []
        for (position, read) in reads.enumerated() {
            if let match = matched[position] {
                let chain = lexed.chains[match]
                located.append(LiquidFieldRead(path: read.path, range: range(chain.range), rootRange: range(chain.rootRange),
                                               binding: read.binding, role: read.role))
                order.append((chain.range.lowerBound, position))
            } else {
                located.append(LiquidFieldRead(path: read.path, range: nil, rootRange: nil,
                                               binding: read.binding, role: read.role))
                order.append((Int.max, position))
            }
        }
        let sortedOrder = order.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        let sortedReads = sortedOrder.map { located[$0.1] }
        var finalIndex = [Int](repeating: 0, count: reads.count)
        for (index, entry) in sortedOrder.enumerated() { finalIndex[entry.1] = index }
        let index: (Int?) -> Int? = { $0.map { finalIndex[$0] } }

        let localBindings = bindings.map { binding in
            LiquidLocalBinding(name: binding.name, kind: binding.kind, range: range(binding.range),
                               value: binding.value, filters: binding.filters, sources: binding.sources,
                               valueRead: index(binding.valueRead))
        }
        let partialCalls = calls.map { call in
            LiquidPartialCall(kind: call.kind, name: call.name, range: range(call.range),
                              arguments: call.arguments.map { $0.resolved(index) }, with: call.with?.resolved(index),
                              for: call.forArgument?.resolved(index), filledSlots: call.filledSlots)
        }
        try Task.checkCancellation()
        return LiquidFieldReadInspection(reads: sortedReads, bindings: localBindings, partialCalls: partialCalls)
    }

    private func range(_ utf8: Range<Int>?) -> LiquidSourceRange? {
        utf8.map { LiquidSourceRange(template: sourceID, utf8: $0) }
    }

    // MARK: Nodes

    private mutating func walk(_ nodes: [ASTNode], depth: Int) throws {
        for node in nodes { try walk(node, depth: depth) }
    }

    private mutating func walk(_ node: ASTNode, depth: Int) throws {
        try Task.checkCancellation()
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        let next = depth + 1
        switch node {
        case .template(let nodes), .liquid(let nodes), .ifchanged(let nodes):
            try walk(nodes, depth: next)
        case .text, .comment, .raw, .break, .continue:
            break
        case .output(let expression, let location), .echo(let expression, let location):
            beginTag(location?.span)
            try read(expression, role: .output)
        case .assign(let variable, let value, let location):
            beginTag(location?.span)
            let first = reads.count
            let sources = try collect { try $0.read(value, role: .assignedValue) }
            define(variable.string, kind: .assign, range: location?.span, expression: value, sources: sources,
                   valueRead: valueRead(value, from: first))
        case .capture(let variable, let body, let span):
            beginTag(span)
            try walk(body, depth: next)
            define(variable.string, kind: .capture, range: span, expression: nil, sources: [])
        case .increment(let name, let span), .decrement(let name, let span):
            beginTag(span)
            define(name.string, kind: .counter, range: span, expression: nil, sources: [])
        case .if(let condition, let then, let elsif, let fallback, let location):
            // `unless` with `elsif` arrives as `if not condition`.
            beginTag(location?.span)
            if case .unary(.not, let inner) = condition {
                try read(inner, role: .condition)
            } else {
                try read(condition, role: .condition)
            }
            // Walk in source order. Each elsif condition runs only when earlier
            // branches did not; reads in it see the state before the whole if.
            var branches: [Branch] = [Branch(header: nil, body: then)]
            for (expression, body, span) in elsif {
                branches.append(Branch(header: { analysis in
                    analysis.beginTag(span)
                    try analysis.read(expression, role: .condition)
                }, body: body))
            }
            if let fallback { branches.append(Branch(header: nil, body: fallback)) }
            try walkBranches(branches, exhaustive: fallback != nil, depth: next)
        case .unless(let condition, let then, let fallback, let location):
            beginTag(location?.span)
            try read(condition, role: .condition)
            let branches = [Branch(header: nil, body: then)] + (fallback.map { [Branch(header: nil, body: $0)] } ?? [])
            try walkBranches(branches, exhaustive: fallback != nil, depth: next)
        case .case(let value, let branches, let span):
            beginTag(span)
            try read(value, role: .condition)
            // `when a, b` arrives as one branch per value sharing one body.
            var groups: [(values: [LiquidExpression], body: [ASTNode], span: SourceSpan)] = []
            var fallback: [ASTNode]?
            for branch in branches {
                switch branch {
                case .when(let expression, let body, let span):
                    if let last = groups.last, last.span == span, Self.sameStorage(last.body, body) {
                        groups[groups.count - 1].values.append(expression)
                    } else {
                        groups.append(([expression], body, span))
                    }
                case .otherwise(let body):
                    fallback = body
                }
            }
            var walked: [Branch] = groups.map { group in
                Branch(header: { analysis in
                    analysis.beginTag(group.span)
                    for expression in group.values { try analysis.read(expression, role: .condition) }
                }, body: group.body)
            }
            if let fallback { walked.append(Branch(header: nil, body: fallback)) }
            try walkBranches(walked, exhaustive: fallback != nil, depth: next)
        case .for(let variable, let collection, let body, let empty, let params):
            beginTag(params.renderLocation?.span)
            let first = reads.count
            let sources = try collect { analysis in
                try analysis.read(collection, role: .loopCollection)
                if let limit = params.limitExpression { try analysis.read(limit, role: .loopBound) }
                if let offset = params.offsetExpression { try analysis.read(offset, role: .loopBound) }
            }
            let index = define(variable.string, kind: .forLoop, range: params.renderLocation?.span, expression: collection,
                               sources: sources,
                               bindsScope: false, valueRead: valueRead(collection, from: first))
            try walkLoop(variable: variable.string, index: index, body: body, empty: empty, isTable: false, depth: next)
        case .tablerow(let variable, let collection, let body, let params):
            beginTag(params.span)
            let first = reads.count
            let sources = try collect { analysis in
                try analysis.read(collection, role: .loopCollection)
                for bound in [params.cols, params.limit, params.offset].compactMap({ $0 }) {
                    try analysis.read(bound, role: .loopBound)
                }
            }
            let index = define(variable.string, kind: .tablerow, range: params.span, expression: collection,
                               sources: sources, bindsScope: false, valueRead: valueRead(collection, from: first))
            try walkLoop(variable: variable.string, index: index, body: body, empty: nil, isTable: true, depth: next)
        case .cycle(let group, let items, let site):
            beginTag(site.span)
            if let group { try read(group, role: .other) }
            for item in items { try read(item, role: .other) }
        case .include(let template, let reference, let bindings, let alias, let isRender, let location):
            beginTag(location?.span)
            try partialCall(template: template.string, reference: reference, bindings: bindings,
                            alias: alias?.string, isRender: isRender, range: location?.span.range)
        case .customTag(let tag):
            // Application tags: markup expressions are read; the body may run any
            // number of times and is walked once, as written.
            beginTag(tag.location?.span)
            if let kind = tag.definition.builtin, kind == .layout || kind == .embed, let reference = tag.partial {
                try layoutCall(tag, kind: kind == .layout ? .layout : .embed, reference: reference)
            } else {
                for expression in tag.expressions { try read(expression, role: .other) }
            }
            if let body = tag.body { try walk(body, depth: next) }
        }
    }

    private struct Branch {
        let header: ((inout FieldReadAnalysis) throws -> Void)?
        let body: [ASTNode]
    }

    private mutating func walkBranches(_ branches: [Branch], exhaustive: Bool, depth: Int) throws {
        let saved = state
        var results: [State] = []
        for branch in branches {
            state = saved
            try branch.header?(&self)
            try walk(branch.body, depth: depth)
            results.append(state)
        }
        if !exhaustive { results.append(saved) }
        merge(results)
    }

    private mutating func walkLoop(variable: String, index: Int, body: [ASTNode], empty: [ASTNode]?,
                                   isTable: Bool, depth: Int) throws {
        let saved = state
        loopVariables.append((variable, index))
        if isTable { tableDepth += 1 } else { forDepth += 1 }
        if !probing {
            // A later iteration sees assignments made by earlier ones: find them
            // with a throwaway pass, then mark them possible for the real pass.
            var probe = self
            probe.probing = true
            try probe.walk(body, depth: depth)
            for (name, indices) in probe.state.definite where saved.definite[name] != indices {
                state.possible[name] = Array(Set((state.possible[name] ?? []) + indices + (state.definite[name] ?? []))).sorted()
                state.definite[name] = nil
            }
            for (name, indices) in probe.state.possible where saved.possible[name] != indices {
                state.possible[name] = Array(Set((state.possible[name] ?? []) + indices + (state.definite[name] ?? []))).sorted()
                state.definite[name] = nil
            }
        }
        try walk(body, depth: depth)
        let bodyState = state
        if isTable { tableDepth -= 1 } else { forDepth -= 1 }
        loopVariables.removeLast()
        state = saved
        if let empty { try walk(empty, depth: depth) }
        merge([bodyState, state])
    }

    private mutating func merge(_ results: [State]) {
        var merged = State()
        let names = Set(results.flatMap { Array($0.definite.keys) + Array($0.possible.keys) })
        for name in names {
            if results.allSatisfy({ $0.definite[name] != nil }) {
                merged.definite[name] = Array(Set(results.flatMap { $0.definite[name] ?? [] })).sorted()
            } else {
                merged.possible[name] = Array(Set(results.flatMap { ($0.definite[name] ?? []) + ($0.possible[name] ?? []) })).sorted()
            }
        }
        state = merged
    }

    @discardableResult
    private mutating func define(_ name: String, kind: LiquidLocalBinding.Kind, range: SourceSpan?,
                                 expression: LiquidExpression?, sources: [LiquidFieldPath], bindsScope: Bool = true,
                                 valueRead: Int? = nil) -> Int {
        let (value, filters) = expression.map(Self.valueAndFilters) ?? (nil, [])
        bindings.append(PendingBinding(name: name, kind: kind, range: range?.range, value: value, filters: filters,
                                       sources: sources, valueRead: valueRead))
        let index = bindings.count - 1
        if bindsScope {
            state.definite[name] = [index]
            state.possible[name] = nil
        }
        return index
    }

    private mutating func partialCall(template: String, reference: LiquidExpression, bindings: PartialBindings?,
                                      alias: String?, isRender: Bool, range: Range<Int>?) throws {
        let name: LiquidPartialCall.Name
        if case .literal(.string(let literal)) = reference {
            name = .literal(literal.string)
        } else {
            try read(reference, role: .partialName)
            name = .dynamic(Self.valueSource(reference))
        }
        var arguments: [PendingArgument] = []
        var with: PendingArgument?
        var forArgument: PendingArgument?
        let baseName: String = {
            if case .literal(let literal) = name {
                let candidate = URL(fileURLWithPath: literal).deletingPathExtension().lastPathComponent
                return candidate.isEmpty ? "item" : candidate
            }
            return alias ?? "item"
        }()
        if let bindings {
            func argument(_ name: String, _ expression: LiquidExpression) throws -> PendingArgument {
                let first = reads.count
                try read(expression, role: .partialArgument)
                let (value, filters) = Self.valueAndFilters(expression)
                return PendingArgument(name: name, value: value, filters: filters,
                                       valueRead: valueRead(expression, from: first))
            }
            if let expression = bindings.withExpression { with = try argument(alias ?? baseName, expression) }
            if let expression = bindings.forExpression { forArgument = try argument(alias ?? baseName, expression) }
            for key in bindings.order {
                guard let expression = bindings[key] else { continue }
                arguments.append(try argument(key, expression))
            }
        }
        calls.append(PendingCall(range: range, kind: isRender ? .render : .include, name: name, arguments: arguments,
                                 with: with, forArgument: forArgument))
    }

    private mutating func layoutCall(_ tag: CustomTagNode, kind: LiquidPartialCall.Kind,
                                     reference: LiquidExpression) throws {
        let name: LiquidPartialCall.Name
        if case .literal(.string(let literal)) = reference {
            name = .literal(literal.string)
        } else {
            try read(reference, role: .partialName)
            name = .dynamic(Self.valueSource(reference))
        }
        var arguments: [PendingArgument] = []
        for (key, expression) in tag.namedArguments {
            let first = reads.count
            try read(expression, role: .partialArgument)
            let (value, filters) = Self.valueAndFilters(expression)
            arguments.append(PendingArgument(name: key, value: value, filters: filters,
                                             valueRead: valueRead(expression, from: first)))
        }
        // Only top-level blocks fill; the assembler already rejects the rest.
        var filled: [String] = []
        for node in tag.body ?? [] {
            if case .customTag(let block) = node, block.definition.builtin == .block, !block.markup.isEmpty,
               !filled.contains(block.markup) {
                filled.append(block.markup)
            }
        }
        calls.append(PendingCall(range: tag.location?.span.range, kind: kind, name: name, arguments: arguments,
                                 with: nil, forArgument: nil, filledSlots: filled))
    }

    private mutating func beginTag(_ span: SourceSpan?) {
        currentTag = span?.range
    }

    /// The pending read of an expression's base path, recorded from `first` on.
    private func valueRead(_ expression: LiquidExpression, from first: Int) -> Int? {
        guard case .path(let path) = Self.valueAndFilters(expression).0 else { return nil }
        return (first..<reads.count).first { reads[$0].path == path }
    }

    private static func sameStorage(_ left: [ASTNode], _ right: [ASTNode]) -> Bool {
        left.withUnsafeBufferPointer { a in right.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress && a.count == b.count } }
    }

    // MARK: Expressions

    private mutating func collect(_ body: (inout FieldReadAnalysis) throws -> Void) throws -> [LiquidFieldPath] {
        collecting.append([])
        try body(&self)
        var unique: [LiquidFieldPath] = []
        var seen: Set<LiquidFieldPath> = []
        for path in collecting.removeLast() where seen.insert(path).inserted { unique.append(path) }
        return unique
    }

    private mutating func read(_ expression: LiquidExpression, role: LiquidFieldRead.Role, depth: Int = 0) throws {
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        let next = depth + 1
        if let chain = Self.chain(expression) {
            record(chain.path, role: role)
            for key in chain.dynamicKeys { try read(key, role: .dynamicKey, depth: next) }
            return
        }
        switch expression {
        case .literal:
            break
        case .variable:
            // The bare-bracket root `[expr]` names a variable dynamically.
            break
        case .access(let base, let key, _):
            try read(base, role: role, depth: next)
            if case .literal = key {} else { try read(key, role: .dynamicKey, depth: next) }
        case .binary(let left, _, let right), .unknownCondition(let left, _, let right), .range(let left, let right):
            try read(left, role: role, depth: next)
            try read(right, role: role, depth: next)
        case .unary(_, let value), .systemAccess(let value, _), .test(let value, _):
            try read(value, role: role, depth: next)
        case .filtered(let value, let filters):
            try read(value, role: role, depth: next)
            for filter in filters {
                for argument in filter.arguments { try read(argument, role: .filterArgument, depth: next) }
                for named in filter.namedArguments { try read(named.value, role: .filterArgument, depth: next) }
            }
        case .call(_, let arguments):
            for argument in arguments { try read(argument.value, role: role, depth: next) }
        }
    }

    private mutating func record(_ path: LiquidFieldPath, role: LiquidFieldRead.Role) {
        let root = path.root
        let binding: LiquidFieldRead.Binding
        if let loop = loopVariables.last(where: { $0.0.utf8.elementsEqual(root.utf8) }) {
            binding = .loopVariable(bindingIndex: loop.1)
        } else if (root == "forloop" && forDepth > 0) || (root == "tablerowloop" && tableDepth > 0) {
            binding = .loopObject
        } else if let indices = state.definite[root] {
            binding = .local(bindingIndices: indices)
        } else if let indices = state.possible[root] {
            binding = .maybeLocal(bindingIndices: indices)
        } else {
            binding = .input
        }
        reads.append(PendingRead(path: path, binding: binding, role: role, tag: currentTag))
        if !collecting.isEmpty { collecting[collecting.count - 1].append(path) }
    }

    /// A variable-rooted access chain: its path and the expressions of its dynamic keys.
    static func chain(_ expression: LiquidExpression) -> (path: LiquidFieldPath, dynamicKeys: [LiquidExpression])? {
        var steps: [LiquidFieldPath.Step] = []
        var keys: [LiquidExpression] = []
        var current = expression
        while true {
            switch current {
            case .variable(let name):
                guard !name.isEmpty else { return nil }
                return (LiquidFieldPath(name.string, steps: steps.reversed()), keys.reversed())
            case .access(let base, let key, _):
                switch key {
                case .literal(.string(let name)): steps.append(.key(name.string))
                case .literal(.integer(let index)): steps.append(.index(index))
                case .literal(.number(let number, _)) where number.rounded(.towardZero) == number
                    && abs(number) < 9.0e18:
                    steps.append(.index(Int64(number)))
                default:
                    steps.append(.dynamic)
                    keys.append(key)
                }
                current = base
            default:
                return nil
            }
        }
    }

    static func valueSource(_ expression: LiquidExpression) -> LiquidValueSource {
        if let chain = chain(expression) { return .path(chain.path) }
        if case .literal(let value) = expression, let literal = literalValue(value) { return .literal(literal) }
        return .expression
    }

    static func valueAndFilters(_ expression: LiquidExpression) -> (LiquidValueSource, [LiquidFilterStep]) {
        guard case .filtered(let base, let filters) = expression else { return (valueSource(expression), []) }
        return (valueSource(base), filters.map { filter in
            LiquidFilterStep(name: filter.name.string, positional: filter.arguments.map(valueSource),
                             named: filter.namedArguments.map { LiquidNamedArgument(name: $0.name, value: valueSource($0.value)) })
        })
    }

    private static func literalValue(_ value: Value) -> LiquidValue? {
        switch value {
        case .string(let string): return .string(string.string)
        case .integer(let integer): return .integer(integer)
        case .number(let number, let isFloat):
            if !isFloat, number.rounded(.towardZero) == number, abs(number) < 9.0e18 { return .integer(Int64(number)) }
            return number.isFinite ? .number(number) : nil
        case .boolean(let bool): return .bool(bool)
        case .null: return .null
        case .special, .array, .dictionary: return nil
        }
    }
}

// MARK: - Source ranges

/// Finds variable chains and tags in the original source, so AST reads can be
/// given byte ranges. It never parses expressions for meaning; reads it cannot
/// match keep a nil range.
internal struct FieldReadLexer {
    struct Chain { let path: LiquidFieldPath; let range: Range<Int>; let rootRange: Range<Int>; let tag: Int }
    struct Tag { let name: String; let range: Range<Int>; let firstIdentifier: String? }

    let bytes: [UInt8]
    init(source: String) { bytes = Array(source.utf8) }

    private(set) var chains: [Chain] = []
    private(set) var tags: [Tag] = []
    private var currentTag = -1

    func scan() -> (chains: [Chain], tags: [Tag]) {
        var lexer = self
        lexer.scanTemplate()
        lexer.chains.sort { $0.range.lowerBound < $1.range.lowerBound }
        return (lexer.chains, lexer.tags)
    }

    private func find(_ needle: [UInt8], from start: Int) -> Int? {
        guard !needle.isEmpty, bytes.count >= needle.count else { return nil }
        var index = start
        while index + needle.count <= bytes.count {
            if bytes[index] == needle[0], Array(bytes[index..<index + needle.count]) == needle { return index }
            index += 1
        }
        return nil
    }

    private mutating func scanTemplate() {
        var index = 0
        while index + 1 < bytes.count {
            guard bytes[index] == 123, bytes[index + 1] == 123 || bytes[index + 1] == 37 else { index += 1; continue }
            if bytes[index + 1] == 123 {
                guard let close = find([125, 125], from: index + 2) else { return }
                var start = index + 2
                if start < close, bytes[start] == 45 { start += 1 }
                var end = close
                if end > start, bytes[end - 1] == 45 { end -= 1 }
                tags.append(Tag(name: "{{", range: index..<(close + 2), firstIdentifier: nil))
                currentTag = tags.count - 1
                lexExpression(start, end)
                index = close + 2
                continue
            }
            guard let close = find([37, 125], from: index + 2) else { return }
            var start = index + 2
            if start < close, bytes[start] == 45 { start += 1 }
            var end = close
            if end > start, bytes[end - 1] == 45 { end -= 1 }
            let tagRange = index..<(close + 2)
            index = close + 2
            var cursor = skipSpace(start, end)
            guard cursor < end else { continue }
            if bytes[cursor] == 35 { continue } // inline comment
            let nameEnd = identifierEnd(cursor, end)
            let name = String(decoding: bytes[cursor..<nameEnd], as: UTF8.self)
            cursor = nameEnd
            switch name {
            case "raw", "comment", "doc":
                index = skipBlock(named: name, from: index)
            case "liquid":
                lexLiquidLines(cursor, end)
            default:
                record(tag: name, range: tagRange, header: cursor, end)
            }
        }
    }

    private func skipBlock(named name: String, from start: Int) -> Int {
        var index = start
        let closing = Array("end\(name)".utf8)
        while let open = find([123, 37], from: index) {
            guard let close = find([37, 125], from: open + 2) else { return bytes.count }
            var cursor = open + 2
            if cursor < close, bytes[cursor] == 45 { cursor += 1 }
            cursor = skipSpace(cursor, close)
            let end = identifierEnd(cursor, close)
            if Array(bytes[cursor..<end]) == closing { return close + 2 }
            index = close + 2
        }
        return bytes.count
    }

    private mutating func lexLiquidLines(_ start: Int, _ end: Int) {
        var lineStart = start
        var skipping: String?
        while lineStart < end {
            var lineEnd = lineStart
            while lineEnd < end, bytes[lineEnd] != 10 { lineEnd += 1 }
            var cursor = skipSpace(lineStart, lineEnd)
            if cursor < lineEnd {
                let nameEnd = identifierEnd(cursor, lineEnd)
                let name = String(decoding: bytes[cursor..<nameEnd], as: UTF8.self)
                if let block = skipping {
                    if name == "end" + block { skipping = nil }
                } else if bytes[cursor] == 35 {
                    // comment line
                } else if name == "comment" || name == "raw" || name == "doc" {
                    skipping = name
                } else {
                    cursor = nameEnd
                    var trimmed = lineEnd
                    while trimmed > cursor, isSpace(bytes[trimmed - 1]) { trimmed -= 1 }
                    record(tag: name, range: skipSpace(lineStart, lineEnd)..<trimmed, header: cursor, lineEnd)
                }
            }
            lineStart = lineEnd + 1
        }
    }

    private mutating func record(tag name: String, range: Range<Int>, header start: Int, _ end: Int) {
        let first = skipSpace(start, end)
        let firstEnd = identifierEnd(first, end)
        let identifier = firstEnd > first ? String(decoding: bytes[first..<firstEnd], as: UTF8.self) : nil
        let canonical = name == "elseif" || name == "else_if" ? "elsif" : name
        tags.append(Tag(name: canonical, range: range, firstIdentifier: identifier))
        currentTag = tags.count - 1
        switch name {
        case "capture", "increment", "decrement":
            return
        case "assign":
            // Skip the target; the value starts after `=`.
            var cursor = firstEnd
            while cursor < end, bytes[cursor] != 61 { cursor += 1 }
            lexExpression(min(cursor + 1, end), end)
        case "for", "tablerow":
            lexExpression(firstEnd, end)
        case "cycle":
            // A leading `name:` is the group expression, a read in its own right.
            let afterName = skipSpace(firstEnd, end)
            if firstEnd > first, afterName < end, bytes[afterName] == 58, let identifier {
                chains.append(Chain(path: LiquidFieldPath(identifier), range: first..<firstEnd, rootRange: first..<firstEnd,
                                   tag: currentTag))
                lexExpression(afterName + 1, end)
            } else {
                lexExpression(start, end)
            }
        default:
            lexExpression(start, end)
        }
    }

    private func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12 }
    private func skipSpace(_ start: Int, _ end: Int) -> Int {
        var index = start
        while index < end, isSpace(bytes[index]) { index += 1 }
        return index
    }
    private func isIdentifierStart(_ byte: UInt8) -> Bool {
        byte == 95 || (byte | 0x20 >= 97 && byte | 0x20 <= 122) || byte >= 0x80
    }
    private func isIdentifierByte(_ byte: UInt8) -> Bool {
        isIdentifierStart(byte) || (byte >= 48 && byte <= 57) || byte == 45 || byte == 63
    }
    private func identifierEnd(_ start: Int, _ end: Int) -> Int {
        guard start < end, isIdentifierStart(bytes[start]) else { return start }
        var index = start + 1
        while index < end, isIdentifierByte(bytes[index]) {
            // A trailing dash before `}}`/`%}` is whitespace control, not part of a name.
            index += 1
        }
        return index
    }
    private func skipString(_ start: Int, _ end: Int) -> Int {
        let quote = bytes[start]
        var index = start + 1
        while index < end, bytes[index] != quote { index += 1 }
        return min(index + 1, end)
    }

    private mutating func lexExpression(_ start: Int, _ end: Int) {
        var index = start
        var previous: UInt8 = 0
        var afterAs = false
        while index < end {
            let byte = bytes[index]
            if isSpace(byte) { index += 1; continue }
            if byte == 34 || byte == 39 { index = skipString(index, end); previous = 34; continue }
            if byte == 91 {
                // A bare bracket root names its variable dynamically.
                index = lexBracket(index, end).next
                previous = 93
                continue
            }
            if isIdentifierStart(byte) {
                let nameEnd = identifierEnd(index, end)
                let name = String(decoding: bytes[index..<nameEnd], as: UTF8.self)
                let following = skipSpace(nameEnd, end)
                let isLabel = following < end && bytes[following] == 58
                let isFilterName = previous == 124
                if isLabel || isFilterName || afterAs {
                    afterAs = false
                    index = nameEnd
                    previous = 97
                    continue
                }
                afterAs = name == "as"
                index = lexChain(root: name, start: index, rootEnd: nameEnd, end)
                previous = 97
                continue
            }
            previous = byte
            index += 1
        }
    }

    /// Lexes `root(.key | [x])*` and records it; returns the index after the chain.
    private mutating func lexChain(root: String, start: Int, rootEnd: Int, _ end: Int) -> Int {
        var steps: [LiquidFieldPath.Step] = []
        var index = rootEnd
        var chainEnd = rootEnd
        while true {
            let next = skipSpace(index, end)
            guard next < end else { break }
            if bytes[next] == 46, next + 1 < end, bytes[next + 1] != 46 {
                let keyStart = skipSpace(next + 1, end)
                let keyEnd = identifierEnd(keyStart, end)
                guard keyEnd > keyStart else { break }
                steps.append(.key(String(decoding: bytes[keyStart..<keyEnd], as: UTF8.self)))
                index = keyEnd
                chainEnd = keyEnd
            } else if bytes[next] == 91 {
                let bracket = lexBracket(next, end)
                steps.append(bracket.step)
                index = bracket.next
                chainEnd = bracket.next
            } else {
                break
            }
        }
        chains.append(Chain(path: LiquidFieldPath(root, steps: steps), range: start..<chainEnd, rootRange: start..<rootEnd,
                            tag: currentTag))
        return chainEnd
    }

    /// Lexes `[ ... ]`: a literal key or index, or a dynamic key whose own chains are recorded.
    private mutating func lexBracket(_ open: Int, _ end: Int) -> (step: LiquidFieldPath.Step, next: Int) {
        var depth = 0
        var index = open
        var close = end
        while index < end {
            let byte = bytes[index]
            if byte == 34 || byte == 39 { index = skipString(index, end); continue }
            if byte == 91 { depth += 1 }
            if byte == 93 { depth -= 1; if depth == 0 { close = index; break } }
            index += 1
        }
        let innerStart = skipSpace(open + 1, close)
        var innerEnd = close
        while innerEnd > innerStart, isSpace(bytes[innerEnd - 1]) { innerEnd -= 1 }
        let next = min(close + 1, end)
        if innerStart < innerEnd, bytes[innerStart] == 34 || bytes[innerStart] == 39,
           skipString(innerStart, innerEnd) == innerEnd, bytes[innerEnd - 1] == bytes[innerStart], innerEnd - innerStart >= 2 {
            return (.key(String(decoding: bytes[(innerStart + 1)..<(innerEnd - 1)], as: UTF8.self)), next)
        }
        let text = String(decoding: bytes[innerStart..<innerEnd], as: UTF8.self)
        if let integer = Int64(text) { return (.index(integer), next) }
        if let number = Double(text), number.rounded(.towardZero) == number, abs(number) < 9.0e18,
           text.contains(".") { return (.index(Int64(number)), next) }
        lexExpression(innerStart, innerEnd)
        return (.dynamic, next)
    }
}
