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
    /// `render` and `include` calls, in source order.
    public let partialCalls: [LiquidPartialCall]
}

/// One place where an expression takes a value from a name.
public struct LiquidFieldRead: Sendable, Hashable {
    /// Where the root name comes from at this point of the template.
    public enum Binding: Sendable, Hashable {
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
    public enum Role: Sendable, Hashable {
        case output, condition, filterArgument, loopCollection, loopBound,
             assignedValue, partialName, partialArgument, dynamicKey, other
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
public enum LiquidValueSource: Sendable, Equatable {
    /// A field path, such as `site.posts` or `entry.author`.
    case path(LiquidFieldPath)
    /// A literal: string, number, boolean or nil.
    case literal(LiquidValue)
    /// An operator, range or other composite expression.
    case expression
}

/// A named filter argument.
public struct LiquidNamedArgument: Sendable, Equatable {
    public let name: String
    public let value: LiquidValueSource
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
    public init(name: String, positional: [LiquidValueSource] = [], named: [LiquidNamedArgument] = []) {
        self.name = name; self.positional = positional; self.named = named
    }
}

/// A local name defined by the template.
public struct LiquidLocalBinding: Sendable, Equatable {
    public enum Kind: Sendable, Hashable { case assign, capture, forLoop, tablerow, counter }
    /// The name being defined.
    public let name: String
    public let kind: Kind
    /// The defining tag; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// `assign` value or loop collection before filters; nil for `capture` and counters.
    public let value: LiquidValueSource?
    /// The filter chain applied to ``value``, in order.
    public let filters: [LiquidFilterStep]
    /// Every path read by the defining expression, including filter arguments.
    public let sources: [LiquidFieldPath]
}

/// A value passed to a partial, and the name it has there.
public struct LiquidPartialArgument: Sendable, Equatable {
    /// The name under which the value is visible inside the partial.
    public let name: String
    public let value: LiquidValueSource
    public let filters: [LiquidFilterStep]
    public init(name: String, value: LiquidValueSource, filters: [LiquidFilterStep] = []) {
        self.name = name; self.value = value; self.filters = filters
    }
}

/// One `render` or `include` call.
public struct LiquidPartialCall: Sendable, Equatable {
    public enum Kind: Sendable, Hashable { case render, include }
    public enum Name: Sendable, Equatable { case literal(String), dynamic(LiquidValueSource) }
    public let kind: Kind
    public let name: Name
    /// The call tag; nil when it could not be located.
    public let range: LiquidSourceRange?
    /// Named arguments (`name: author.name`) in source order.
    public let arguments: [LiquidPartialArgument]
    /// `with value as alias`; the name is the alias or the partial's base name.
    public let with: LiquidPartialArgument?
    /// `for values as alias`: the partial runs once per element under that name.
    public let `for`: LiquidPartialArgument?
}

extension LiquidEngine {
    /// Reports every field read of a parsed template with its path, UTF-8 source
    /// range and binding, without rendering. The template keeps its parser mode.
    public func inspectFieldReads(_ template: LiquidTemplate) throws -> LiquidFieldReadInspection {
        try limits.validate()
        guard template.source.utf8.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var analysis = FieldReadAnalysis(source: template.source, sourceID: .root, limits: limits)
        return try analysis.run(template.ast)
    }

    /// Parses a source with the given mode and reports its field reads.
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
    }

    private struct PendingBinding {
        let name: String
        let kind: LiquidLocalBinding.Kind
        let tagName: String
        let value: LiquidValueSource?
        let filters: [LiquidFilterStep]
        let sources: [LiquidFieldPath]
    }

    private struct PendingCall {
        let isRender: Bool
        let call: (LiquidSourceRange?) -> LiquidPartialCall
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

    init(source: String, sourceID: LiquidSourceID, limits: LiquidLimits) {
        self.source = source
        self.sourceID = sourceID
        self.limits = limits
    }

    mutating func run(_ ast: ASTNode) throws -> LiquidFieldReadInspection {
        try walk(ast, depth: 0)
        let lexed = FieldReadLexer(source: source).scan()
        // Reads: match each AST read to a lexed chain with the same path,
        // preferring the next unused candidate in source order.
        var used = [Bool](repeating: false, count: lexed.chains.count)
        var cursor = 0
        var located: [LiquidFieldRead] = []
        var order: [(Int, Int)] = []
        for (position, read) in reads.enumerated() {
            try Task.checkCancellation()
            var match: Int?
            var index = cursor
            while index < lexed.chains.count {
                if !used[index], lexed.chains[index].path == read.path { match = index; break }
                index += 1
            }
            if match == nil {
                index = 0
                while index < min(cursor, lexed.chains.count) {
                    if !used[index], lexed.chains[index].path == read.path { match = index; break }
                    index += 1
                }
            }
            if let match {
                used[match] = true
                cursor = match + 1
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
        let sortedReads = order.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }.map { located[$0.1] }

        // Tags: the k-th AST definition of a kind is matched to the next tag of
        // that name whose header names the same variable.
        var tagCursor: [String: Int] = [:]
        func locateTag(_ name: String, variable: String?) -> LiquidSourceRange? {
            let candidates = lexed.tags
            var index = tagCursor[name] ?? 0
            while index < candidates.count {
                let tag = candidates[index]
                if tag.name == name, variable == nil || tag.firstIdentifier == variable {
                    tagCursor[name] = index + 1
                    return range(tag.range)
                }
                index += 1
            }
            return nil
        }
        let localBindings = bindings.map { binding in
            LiquidLocalBinding(name: binding.name, kind: binding.kind,
                               range: locateTag(binding.tagName, variable: binding.kind == .counter || binding.kind == .assign
                                    || binding.kind == .capture || binding.kind == .forLoop || binding.kind == .tablerow ? binding.name : nil),
                               value: binding.value, filters: binding.filters, sources: binding.sources)
        }
        var partialCalls: [LiquidPartialCall] = []
        for call in calls {
            partialCalls.append(call.call(locateTag(call.isRender ? "render" : "include", variable: nil)))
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
        case .output(let expression, _), .echo(let expression, _):
            try read(expression, role: .output)
        case .assign(let variable, let value, _):
            let sources = try collect { try $0.read(value, role: .assignedValue) }
            define(variable.string, kind: .assign, tagName: "assign", expression: value, sources: sources)
        case .capture(let variable, let body):
            try walk(body, depth: next)
            define(variable.string, kind: .capture, tagName: "capture", expression: nil, sources: [])
        case .increment(let name):
            define(name.string, kind: .counter, tagName: "increment", expression: nil, sources: [])
        case .decrement(let name):
            define(name.string, kind: .counter, tagName: "decrement", expression: nil, sources: [])
        case .if(let condition, let then, let elsif, let fallback, _):
            try read(condition, role: .condition)
            var branches: [[ASTNode]] = [then]
            // Each elsif condition runs only when earlier branches did not;
            // reads in it see the state before the whole if.
            for (expression, body) in elsif {
                try read(expression, role: .condition)
                branches.append(body)
            }
            if let fallback { branches.append(fallback) }
            try walkBranches(branches, exhaustive: fallback != nil, depth: next)
        case .unless(let condition, let then, let fallback, _):
            try read(condition, role: .condition)
            try walkBranches(fallback.map { [then, $0] } ?? [then], exhaustive: fallback != nil, depth: next)
        case .case(let value, let branches):
            try read(value, role: .condition)
            var bodies: [[ASTNode]] = []
            var exhaustive = false
            for branch in branches {
                switch branch {
                case .when(let expression, let body):
                    try read(expression, role: .condition)
                    bodies.append(body)
                case .otherwise(let body):
                    exhaustive = true
                    bodies.append(body)
                }
            }
            try walkBranches(bodies, exhaustive: exhaustive, depth: next)
        case .for(let variable, let collection, let body, let empty, let params):
            let sources = try collect { analysis in
                try analysis.read(collection, role: .loopCollection)
                if let limit = params.limitExpression { try analysis.read(limit, role: .loopBound) }
                if let offset = params.offsetExpression { try analysis.read(offset, role: .loopBound) }
            }
            let index = define(variable.string, kind: .forLoop, tagName: "for", expression: collection, sources: sources,
                               bindsScope: false)
            try walkLoop(variable: variable.string, index: index, body: body, empty: empty, isTable: false, depth: next)
        case .tablerow(let variable, let collection, let body, let params):
            let sources = try collect { analysis in
                try analysis.read(collection, role: .loopCollection)
                for bound in [params.cols, params.limit, params.offset].compactMap({ $0 }) {
                    try analysis.read(bound, role: .loopBound)
                }
            }
            let index = define(variable.string, kind: .tablerow, tagName: "tablerow", expression: collection,
                               sources: sources, bindsScope: false)
            try walkLoop(variable: variable.string, index: index, body: body, empty: nil, isTable: true, depth: next)
        case .cycle(let group, let items, _):
            if let group { try read(group, role: .other) }
            for item in items { try read(item, role: .other) }
        case .include(let template, let reference, let bindings, let alias, let isRender, _):
            try partialCall(template: template.string, reference: reference, bindings: bindings,
                            alias: alias?.string, isRender: isRender)
        }
    }

    private mutating func walkBranches(_ branches: [[ASTNode]], exhaustive: Bool, depth: Int) throws {
        let saved = state
        var results: [State] = []
        for branch in branches {
            state = saved
            try walk(branch, depth: depth)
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
    private mutating func define(_ name: String, kind: LiquidLocalBinding.Kind, tagName: String,
                                 expression: LiquidExpression?, sources: [LiquidFieldPath], bindsScope: Bool = true) -> Int {
        let (value, filters) = expression.map(Self.valueAndFilters) ?? (nil, [])
        bindings.append(PendingBinding(name: name, kind: kind, tagName: tagName, value: value, filters: filters,
                                       sources: sources))
        let index = bindings.count - 1
        if bindsScope {
            state.definite[name] = [index]
            state.possible[name] = nil
        }
        return index
    }

    private mutating func partialCall(template: String, reference: LiquidExpression, bindings: PartialBindings?,
                                      alias: String?, isRender: Bool) throws {
        let name: LiquidPartialCall.Name
        if case .literal(.string(let literal)) = reference {
            name = .literal(literal.string)
        } else {
            try read(reference, role: .partialName)
            name = .dynamic(Self.valueSource(reference))
        }
        var arguments: [LiquidPartialArgument] = []
        var with: LiquidPartialArgument?
        var forArgument: LiquidPartialArgument?
        let baseName: String = {
            if case .literal(let literal) = name {
                let candidate = URL(fileURLWithPath: literal).deletingPathExtension().lastPathComponent
                return candidate.isEmpty ? "item" : candidate
            }
            return alias ?? "item"
        }()
        if let bindings {
            if let expression = bindings.withExpression {
                try read(expression, role: .partialArgument)
                let (value, filters) = Self.valueAndFilters(expression)
                with = LiquidPartialArgument(name: alias ?? baseName, value: value, filters: filters)
            }
            if let expression = bindings.forExpression {
                try read(expression, role: .partialArgument)
                let (value, filters) = Self.valueAndFilters(expression)
                forArgument = LiquidPartialArgument(name: alias ?? baseName, value: value, filters: filters)
            }
            for key in bindings.order {
                guard let expression = bindings[key] else { continue }
                try read(expression, role: .partialArgument)
                let (value, filters) = Self.valueAndFilters(expression)
                arguments.append(LiquidPartialArgument(name: key, value: value, filters: filters))
            }
        }
        let kind: LiquidPartialCall.Kind = isRender ? .render : .include
        let capturedArguments = arguments, capturedWith = with, capturedFor = forArgument
        calls.append(PendingCall(isRender: isRender) { range in
            LiquidPartialCall(kind: kind, name: name, range: range, arguments: capturedArguments,
                              with: capturedWith, for: capturedFor)
        })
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
        reads.append(PendingRead(path: path, binding: binding, role: role))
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
    struct Chain { let path: LiquidFieldPath; let range: Range<Int>; let rootRange: Range<Int> }
    struct Tag { let name: String; let range: Range<Int>; let firstIdentifier: String? }

    let bytes: [UInt8]
    init(source: String) { bytes = Array(source.utf8) }

    private(set) var chains: [Chain] = []
    private(set) var tags: [Tag] = []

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
        tags.append(Tag(name: name, range: range, firstIdentifier: identifier))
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
                chains.append(Chain(path: LiquidFieldPath(identifier), range: first..<firstEnd, rootRange: first..<firstEnd))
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
        chains.append(Chain(path: LiquidFieldPath(root, steps: steps), range: start..<chainEnd, rootRange: start..<rootEnd))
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
