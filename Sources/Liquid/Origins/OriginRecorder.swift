// SPDX-License-Identifier: Apache-2.0
//
// Output-origin recording for `LiquidReportOptions.recordOrigins`.
//
// This file is outside Sources/Liquid/Rendering on purpose: the generated
// synchronous renderer copies only that directory, and recording always runs
// on the asynchronous path. The renderer reaches this code through single
// lines marked `// sync:` that the generated copy drops, so a render without
// recording runs exactly the code it ran before.
//
// How it works. Leaves that produce output (text, `{{ }}`, `echo`) append an
// entry to a log: byte count, template bytes and input origin. Every
// `renderNode` call then compares the bytes its node returned with the bytes
// logged since it started. When they agree, the entries describe that output
// exactly. When they do not (blank suppression, ifchanged, recovered errors,
// engine text such as tablerow cells), the entries are replaced by one entry
// for the node's whole output whose inputs are unknown. Output is never
// compared as text: only byte counts of the node's own result are checked.
// Value origins travel next to values: in parallel scope frames inside the
// rendering context (see RenderingContext.tracksOrigins) and through filters.

import Foundation

/// Origins of the variables of one scope set, kept in lockstep with
/// `RuntimeSelfScope` while origins are recorded.
internal struct OriginFrames {
    var variables: [String: ValueOrigin] = [:]
    var scopes: [[String: ValueOrigin]] = []
    var current: [String: ValueOrigin]?
}

/// Where a runtime value came from.
internal indirect enum ValueOrigin {
    /// A literal or engine value.
    case none
    /// The unchanged value at an input path.
    case path(LiquidFieldPath)
    /// Computed from these inputs; `complete` is false when one is unknown.
    case derived([LiquidFieldPath], complete: Bool)
    /// An array whose elements have these origins.
    case elements([ValueOrigin])
    /// A captured string and the log entries that produced its bytes.
    case captured([OriginRecorder.Entry])
    /// Not established; inputs seen on the way.
    case unknown([LiquidFieldPath])
    /// One of these, which cannot be told apart (identical candidates).
    case candidates([ValueOrigin])

    /// The origin of a value taken from one of several identical candidates.
    static func oneOf(_ origins: [ValueOrigin]) -> ValueOrigin {
        guard let first = origins.first else { return .unknown([]) }
        if origins.count == 1 { return first }
        if case .path(let path) = first,
           origins.allSatisfy({ if case .path(let other) = $0 { return other == path }; return false }) {
            return first
        }
        return .candidates(origins)
    }

    /// This origin as a filter sees it; inexact origins become `.unknown`.
    var declared: LiquidValueOrigin {
        switch self {
        case .none: return .none
        case .path(let path): return .path(path)
        case .derived(let paths, let complete): return complete ? .derived(paths) : .unknown
        case .elements(let elements): return .elements(elements.map(\.declared))
        case .candidates: return .derived(paths)
        case .captured, .unknown: return .unknown
        }
    }

    init(_ declared: LiquidValueOrigin) {
        switch declared {
        case .none: self = .none
        case .path(let path): self = .path(path)
        case .derived(let paths): self = .derived(paths, complete: true)
        case .elements(let elements): self = .elements(elements.map(ValueOrigin.init))
        case .unknown: self = .unknown([])
        }
    }

    /// Every input path, in first-use order.
    var paths: [LiquidFieldPath] {
        var result: [LiquidFieldPath] = []
        var seen: Set<LiquidFieldPath> = []
        collect(into: &result, seen: &seen)
        return result
    }

    private func collect(into result: inout [LiquidFieldPath], seen: inout Set<LiquidFieldPath>) {
        switch self {
        case .none: break
        case .path(let path): if seen.insert(path).inserted { result.append(path) }
        case .derived(let paths, _), .unknown(let paths):
            for path in paths where seen.insert(path).inserted { result.append(path) }
        case .elements(let elements), .candidates(let elements):
            for element in elements { element.collect(into: &result, seen: &seen) }
        case .captured(let entries):
            for entry in entries { for path in entry.inputs.paths where seen.insert(path).inserted { result.append(path) } }
        }
    }

    /// False when any part of the value has an unknown origin.
    var isComplete: Bool {
        switch self {
        case .none, .path: return true
        case .derived(_, let complete): return complete
        case .unknown: return false
        case .elements(let elements), .candidates(let elements): return elements.allSatisfy(\.isComplete)
        case .captured(let entries): return entries.allSatisfy(\.inputs.isComplete)
        }
    }

    /// A value computed from this one (a filter result, a size).
    var derived: ValueOrigin {
        switch self {
        case .none: return .none
        case .unknown(let paths): return .unknown(paths)
        default:
            let paths = self.paths
            return paths.isEmpty && isComplete ? .none : .derived(paths, complete: isComplete)
        }
    }

    static func combine(_ origins: [ValueOrigin]) -> ValueOrigin {
        var paths: [LiquidFieldPath] = []
        var seen: Set<LiquidFieldPath> = []
        var complete = true
        for origin in origins {
            if case .unknown = origin { complete = false }
            complete = complete && origin.isComplete
            for path in origin.paths where seen.insert(path).inserted { paths.append(path) }
        }
        if !complete && origins.contains(where: { if case .unknown = $0 { return true }; return false }) {
            return .unknown(paths)
        }
        return paths.isEmpty && complete ? .none : .derived(paths, complete: complete)
    }

    /// The origin of `value[key]` for a key that names a field.
    func child(key: String) -> ValueOrigin {
        switch self {
        case .none: return .none
        case .path(let path): return .path(path.appending(.key(key)))
        case .unknown(let paths): return .unknown(paths)
        case .candidates(let origins): return .oneOf(origins.map { $0.child(key: key) })
        case .elements, .derived, .captured: return derived
        }
    }

    /// The origin of `value[index]` for a resolved, non-negative index.
    func child(index: Int) -> ValueOrigin {
        switch self {
        case .none: return .none
        case .path(let path): return .path(path.appending(.index(Int64(index))))
        case .elements(let elements): return index >= 0 && index < elements.count ? elements[index] : .none
        case .unknown(let paths): return .unknown(paths)
        case .candidates(let origins): return .oneOf(origins.map { $0.child(index: index) })
        case .derived, .captured: return derived
        }
    }

    /// Origins of the elements of an array value with this origin.
    func elementOrigins(count: Int) -> [ValueOrigin] {
        if case .elements(let elements) = self, elements.count == count { return elements }
        return (0..<count).map { child(index: $0) }
    }
}

internal final class OriginRecorder {
    struct Entry {
        var length: Int
        var source: LiquidSourceRange?
        var includeStack: [LiquidSourceRange]
        var inputs: LiquidSegmentInputs
    }

    private struct Loop {
        let origin: ValueOrigin
        let value: RuntimeValue
        let offset: Int
        let count: Int
        let reversed: Bool
    }

    let options: LiquidOriginRecording
    private(set) var log: [Entry] = []
    private var precise = 0
    /// Set by a node that replaced its output with recovered error text.
    var recoveredFailure = false
    /// Set by a resolving custom filter for the result just returned.
    var customFilterOrigin: LiquidValueOrigin?
    /// The origin of the value entering the filter about to run in a tracked chain.
    var filterInputOrigin: ValueOrigin?
    /// Partial call sites from the root inward.
    var callSites: [LiquidSourceRange] = []
    private var loops: [Loop] = []
    private var staged: [String: ValueOrigin] = [:]
    private var withOrigin: ValueOrigin?
    private var includeItemIndex = 0

    /// Collects the read set when one was requested.
    let reads: ReadCollector?

    init(_ options: LiquidOriginRecording, reads: LiquidReadRecording? = nil) {
        self.options = options
        self.reads = reads.map(ReadCollector.init)
    }

    var readSet: LiquidReadSet? { reads?.result }

    var mark: Int { log.count }

    // MARK: Log

    func emit(_ length: Int, source: SourceSpan?, inputs: LiquidSegmentInputs, in renderer: Renderer) {
        guard length > 0 else { return }
        guard precise < options.maxSegments else {
            log.append(Entry(length: length, source: nil, includeStack: [], inputs: .unrecorded))
            return
        }
        precise += 1
        let range = source?.range.map { LiquidSourceRange(template: renderer.currentOriginTemplate, utf8: $0) }
        log.append(Entry(length: length, source: range, includeStack: callSites, inputs: capped(inputs)))
    }

    private func capped(_ inputs: LiquidSegmentInputs) -> LiquidSegmentInputs {
        let limit = options.maxInputsPerSegment
        switch inputs {
        case .derived(let paths, _) where paths.count > limit:
            return .derived(Array(paths.prefix(limit)), complete: false)
        case .unknown(let paths) where paths.count > limit:
            return .unknown(known: Array(paths.prefix(limit)))
        default:
            return inputs
        }
    }

    /// Markup the engine writes around template output, such as table cells.
    func emitMarkup(_ length: Int, span: SourceSpan, in renderer: Renderer) {
        emit(length, source: span.range == nil ? nil : span, inputs: .none, in: renderer)
    }

    func emitValue(_ length: Int, source: SourceSpan?, origin: ValueOrigin, in renderer: Renderer) {
        if case .captured(let entries) = origin, entries.reduce(0, { $0 + $1.length }) == length {
            // The captured bytes are output unchanged: keep their own origins.
            for entry in entries where entry.length > 0 {
                if precise < options.maxSegments, entry.inputs != .unrecorded {
                    precise += 1
                    log.append(entry)
                } else {
                    log.append(Entry(length: entry.length, source: nil, includeStack: [], inputs: .unrecorded))
                }
            }
            return
        }
        emit(length, source: source, inputs: Self.inputs(origin), in: renderer)
    }

    static func inputs(_ origin: ValueOrigin) -> LiquidSegmentInputs {
        switch origin {
        case .none: return .none
        case .path(let path): return .value(path)
        case .unknown(let paths): return .unknown(known: paths)
        case .derived, .elements, .captured, .candidates:
            let paths = origin.paths
            return paths.isEmpty && origin.isComplete ? .none : .derived(paths, complete: origin.isComplete)
        }
    }

    /// Checks a node's output against the entries logged while it rendered.
    func settle(_ node: ASTNode, from mark: Int, output: String, in renderer: Renderer) {
        let count = output.utf8.count
        if recoveredFailure {
            recoveredFailure = false
            discard(from: mark)
            emit(count, source: node.originSpan, inputs: .none, in: renderer)
            return
        }
        var logged = 0
        for index in mark..<log.count { logged += log[index].length }
        if logged == count { return }
        if logged == 0 {
            emit(count, source: node.originSpan, inputs: node.leafInputs, in: renderer)
            return
        }
        var known: [LiquidFieldPath] = []
        var seen: Set<LiquidFieldPath> = []
        for index in mark..<log.count { for path in log[index].inputs.paths where seen.insert(path).inserted { known.append(path) } }
        discard(from: mark)
        emit(count, source: node.originSpan, inputs: .unknown(known: known), in: renderer)
    }

    /// Removes and returns the entries logged since `mark`, for output that is
    /// placed later (layout default slots, `block.super`).
    func detach(from mark: Int?) -> [Entry] {
        guard let mark, mark < log.count else { return [] }
        let entries = Array(log[mark...])
        discard(from: mark)
        return entries
    }

    /// Logs detached entries where their output lands. When they do not add up to
    /// the output's bytes, one segment with unknown inputs stands for it.
    func splice(_ entries: [Entry], byteCount: Int, in renderer: Renderer) {
        guard byteCount > 0 else { return }
        emitValue(byteCount, source: nil, origin: .captured(entries), in: renderer)
    }

    private func discard(from mark: Int) {
        guard mark < log.count else { return }
        for index in mark..<log.count where log[index].inputs != .unrecorded { precise -= 1 }
        log.removeSubrange(mark...)
    }

    /// The finished map; one unknown segment when the log does not add up.
    func finish(output: String) -> LiquidOriginMap {
        let total = output.utf8.count
        guard log.reduce(0, { $0 + $1.length }) == total else {
            let all = total > 0 ? [LiquidOutputSegment(output: 0..<total, source: nil, inputs: .unknown(known: []))] : []
            return LiquidOriginMap(segments: all, isTruncated: false)
        }
        var segments: [LiquidOutputSegment] = []
        var offset = 0
        var truncated = false
        for entry in log {
            let range = offset..<(offset + entry.length)
            offset += entry.length
            if entry.inputs == .unrecorded {
                truncated = true
                if let last = segments.last, last.inputs == .unrecorded {
                    segments[segments.count - 1] = LiquidOutputSegment(output: last.output.lowerBound..<range.upperBound,
                                                                       source: nil, inputs: .unrecorded)
                    continue
                }
            }
            segments.append(LiquidOutputSegment(output: range, source: entry.source, includeStack: entry.includeStack,
                                                inputs: entry.inputs))
        }
        return LiquidOriginMap(segments: segments, isTruncated: truncated)
    }

    // MARK: Capture

    func endCapture(from mark: Int?, byteCount: Int, in context: RenderingContext) {
        guard let mark, mark <= log.count else { return }
        let entries = Array(log[mark...])
        discard(from: mark)
        if entries.reduce(0, { $0 + $1.length }) == byteCount {
            context.pendingOrigin = .captured(entries)
        } else {
            context.pendingOrigin = .unknown(ValueOrigin.captured(entries).paths)
        }
    }

    // MARK: Loops

    func beginLoop(_ collection: LiquidExpression, origin: ValueOrigin?, value: RuntimeValue, offset: Int, count: Int,
                   reversed: Bool, in renderer: Renderer) {
        loops.append(Loop(origin: origin ?? renderer.pureOrigin(collection), value: value, offset: max(0, offset), count: count,
                          reversed: reversed))
    }

    func endLoop() { _ = loops.popLast() }

    func stageLoopItem(_ index: Int, in context: RenderingContext) {
        guard let loop = loops.last else { return }
        let original = loop.reversed ? loop.offset + loop.count - 1 - index : loop.offset + index
        context.pendingOrigin = Self.itemOrigin(of: loop.value, origin: loop.origin, at: original, in: context)
    }

    /// The origin of the item at a position of an iterated collection.
    static func itemOrigin(of value: RuntimeValue, origin: ValueOrigin, at index: Int, in context: RenderingContext) -> ValueOrigin {
        if value.isRange { return .none }
        if value.arrayValue != nil || value.hostSequenceValue != nil { return origin.child(index: index) }
        if case .string = value { return origin }
        // A hash iterates as [key, value] pairs.
        let pairs: [(key: String, value: RuntimeValue)]?
        switch value {
        case .object(let object): pairs = object.map { ($0.key, $0.value) }
        case .record(let record): pairs = record.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        default: pairs = nil
        }
        if let pairs, index < pairs.count { return .elements([origin.derived, origin.child(key: pairs[index].key)]) }
        return origin.derived
    }

    // MARK: Partial bindings

    func resetBindings() {
        staged = [:]
        withOrigin = nil
        includeItemIndex = 0
    }

    func beginBindings(with withExpression: LiquidExpression?, for forExpression: LiquidExpression?, in renderer: Renderer) {
        staged = [:]
        withOrigin = withExpression.map { renderer.pureOrigin($0) }
    }

    func stageBinding(_ name: String, _ expression: LiquidExpression, share: Bool, in renderer: Renderer) {
        let origin = renderer.pureOrigin(expression)
        staged[name] = origin
        if share { renderer.context.pendingOrigin = origin }
    }

    func stageWithAlias(_ alias: String) {
        if let withOrigin { staged[alias] = withOrigin }
    }

    func stageBindingsScope(in context: RenderingContext) {
        context.pendingScopeOrigins = staged
        includeItemIndex = 0
    }

    func stagePartialItem(_ alias: String, expression: LiquidExpression, collection: RuntimeValue, index: Int?,
                          in renderer: Renderer) {
        let origin = renderer.pureOrigin(expression)
        var scope = staged
        scope[alias] = index.map { Self.itemOrigin(of: collection, origin: origin, at: $0, in: renderer.context) } ?? origin
        renderer.context.pendingScopeOrigins = scope
    }

    func stageIncludeItem(expression: LiquidExpression, collection: RuntimeValue, isArray: Bool, in renderer: Renderer) {
        let origin = renderer.pureOrigin(expression)
        renderer.context.pendingOrigin = isArray ? origin.child(index: includeItemIndex) : origin
        includeItemIndex += 1
    }
}

extension LiquidSegmentInputs {
    var paths: [LiquidFieldPath] {
        switch self {
        case .none, .unrecorded: return []
        case .value(let path): return [path]
        case .derived(let paths, _), .unknown(let paths): return paths
        }
    }

    var isComplete: Bool {
        switch self {
        case .none, .value: return true
        case .derived(_, let complete): return complete
        case .unknown, .unrecorded: return false
        }
    }
}

extension ASTNode {
    /// The construct's own bytes, when the parser recorded them.
    var originSpan: SourceSpan? {
        let span: SourceSpan?
        switch self {
        case .text(_, let value), .raw(_, let value): span = value
        case .include(_, _, _, _, _, let location): span = location?.span
        case .tablerow(_, _, _, let params): span = params.span
        case .cycle(_, _, let site): span = site.span
        default: span = renderLocation?.span
        }
        return span?.range == nil ? nil : span
    }

    /// Inputs of output a node produced without logging any entry itself.
    var leafInputs: LiquidSegmentInputs {
        switch self {
        case .text, .raw, .increment, .decrement, .tablerow: return .none
        case .cycle(let group, let items, _):
            _ = group
            return items.allSatisfy { if case .literal = $0 { return true }; return false } ? .none : .unknown(known: [])
        default: return .unknown(known: [])
        }
    }
}

// MARK: - Renderer entry points (async path only)

extension Renderer {
    var currentOriginTemplate: LiquidSourceID {
        diagnosticTemplateNameStack.last.map { .partial($0) } ?? .root
    }

    func renderObservedNode(_ node: ASTNode, _ recorder: OriginRecorder) async throws -> String {
        if let reads = recorder.reads { noteReads(of: node, reads) }
        let mark = recorder.mark
        var isCall = false
        if case .include(_, _, _, _, _, let location) = node {
            recorder.resetBindings()
            recorder.callSites.append(LiquidSourceRange(template: currentOriginTemplate,
                                                        utf8: location?.span.range ?? 0..<0))
            isCall = true
        }
        defer {
            if isCall {
                recorder.callSites.removeLast()
                recorder.resetBindings()
                context.pendingScopeOrigins = nil
            }
        }
        let output = try await renderNodeBody(node)
        recorder.settle(node, from: mark, output: output, in: self)
        return output
    }

    func renderObservedOutput(_ expression: LiquidExpression, node: ASTNode, _ recorder: OriginRecorder) async throws -> String {
        let output: String
        let origin: ValueOrigin
        if case .filtered(let base, let filters) = expression {
            let tracked = try await evaluateFilterChainTracked(base: base, filters: filters, recorder)
            output = try renderStringify(tracked.value)
            origin = tracked.origin
        } else {
            output = try await renderExpressionFast(expression)
            origin = pureOrigin(expression)
        }
        recorder.emitValue(output.utf8.count, source: node.originSpan, origin: origin, in: self)
        return output
    }

    func renderObservedAssign(variable: InlineString, value: LiquidExpression, _ recorder: OriginRecorder) async throws -> String {
        let evaluated: RuntimeValue
        let origin: ValueOrigin
        if case .filtered(let base, let filters) = value {
            let tracked = try await evaluateFilterChainTracked(base: base, filters: filters, recorder)
            evaluated = tracked.value
            origin = tracked.origin
        } else {
            evaluated = try await evaluateExpression(value)
            origin = pureOrigin(value)
        }
        context.pendingOrigin = origin
        context.setRootVariable(variable.string, value: evaluated)
        return ""
    }

    /// Evaluates an iterated collection, tracking element origins through a
    /// filter chain in the loop tag. Nil origin: use ``pureOrigin(_:depth:)``.
    func evaluateLoopCollection(_ expression: LiquidExpression) async throws -> (RuntimeValue, ValueOrigin?) {
        if let recorder = origins, case .filtered(let base, let filters) = expression {
            let tracked = try await evaluateFilterChainTracked(base: base, filters: filters, recorder)
            return (tracked.value, tracked.origin)
        }
        return (try await evaluateExpression(expression), nil)
    }

    /// Runs a filter chain exactly as `evaluateFilteredValueFast` does, tracking
    /// the origin of the value after each filter.
    private func evaluateFilterChainTracked(base: LiquidExpression, filters: [Filter],
                                            _ recorder: OriginRecorder) async throws -> (value: RuntimeValue, origin: ValueOrigin) {
        var value = try await evaluateFilteredBaseValueFast(base)
        var origin = pureOrigin(base)
        for filter in filters {
            recorder.customFilterOrigin = nil
            recorder.filterInputOrigin = origin
            let result = try await applyFilterFast(filter, to: value)
            recorder.filterInputOrigin = nil
            origin = filterOrigin(filter, input: value, inputOrigin: origin, output: result, recorder)
            value = result
        }
        return (value, origin)
    }

    /// Origins handed to a context filter: its input (unknown outside a tracked
    /// chain) and its arguments, positional then named. Nil while not recording.
    func filterContextOrigins(_ filter: Filter) -> (input: LiquidValueOrigin, arguments: [LiquidValueOrigin])? {
        guard let recorder = origins else { return nil }
        let input = recorder.filterInputOrigin?.declared ?? .unknown
        recorder.filterInputOrigin = nil
        let arguments = filter.arguments.map { pureOrigin($0).declared } + filter.namedArguments.map { pureOrigin($0.value).declared }
        return (input, arguments)
    }

    // MARK: Origins of expressions

    /// The origin of an expression's value, found without evaluating anything
    /// that could have effects (no filters, no host callbacks).
    func pureOrigin(_ expression: LiquidExpression, depth: Int = 0) -> ValueOrigin {
        guard depth < 64 else { return .unknown([]) }
        let next = depth + 1
        switch expression {
        case .literal:
            return .none
        case .variable(let name):
            return name.string.isEmpty ? .unknown([]) : context.origin(ofVariable: name.string)
        case .access(let base, let key, let command):
            if case .variable(let name) = base, name.string.isEmpty {
                // `[expr]` names a variable dynamically.
                if let resolved = pureValue(key, depth: next).map(systemPrimary)?.stringValue {
                    return context.origin(ofVariable: resolved)
                }
                return .unknown(pureOrigin(key, depth: next).paths)
            }
            let baseOrigin = pureOrigin(base, depth: next)
            let keyValue: RuntimeValue?
            switch key {
            case .literal(.string(let name)): keyValue = .string(name.string)
            case .literal(.number(let number, _)): keyValue = integerValue(double: number).map { .integer($0) }
            default: keyValue = pureValue(key, depth: next).map(systemPrimary)
            }
            guard let keyValue else {
                return .unknown(ValueOrigin.combine([baseOrigin, pureOrigin(key, depth: next)]).paths)
            }
            let baseValue = pureValue(base, depth: next).map(systemPrimary)
            if let index = keyValue.int64Value ?? keyValue.doubleValue.flatMap({ integerValue(double: $0) }) {
                if let array = baseValue?.arrayValue {
                    let resolved = index < 0 ? Int64(array.count) + index : index
                    guard resolved >= 0, resolved < Int64(array.count) else { return .none }
                    return baseOrigin.child(index: Int(resolved))
                }
                if index >= 0, let position = Int(exactly: index) { return baseOrigin.child(index: position) }
                return baseOrigin.derived
            }
            guard let name = keyValue.stringValue ?? keyValue.safeHTMLValue?.value else { return .none }
            if let baseValue, dictValue(baseValue, forKey: name) == nil, let array = baseValue.arrayValue {
                if command && name == "first" { return array.isEmpty ? .none : baseOrigin.child(index: 0) }
                if command && name == "last" { return array.isEmpty ? .none : baseOrigin.child(index: array.count - 1) }
                if name == "size" { return command ? baseOrigin.derived : .none }
            }
            if let baseValue, name == "size", command, dictValue(baseValue, forKey: name) == nil { return baseOrigin.derived }
            return baseOrigin.child(key: name)
        case .filtered(let base, let filters):
            var parts = [pureOrigin(base, depth: next)]
            for filter in filters {
                parts += filter.arguments.map { pureOrigin($0, depth: next) }
                parts += filter.namedArguments.map { pureOrigin($0.value, depth: next) }
            }
            let combined = ValueOrigin.combine(parts)
            return .derived(combined.paths, complete: false)
        case .binary(let left, _, let right), .range(let left, let right), .unknownCondition(let left, _, let right):
            return ValueOrigin.combine([pureOrigin(left, depth: next), pureOrigin(right, depth: next)])
        case .unary(_, let value), .test(let value, _):
            return pureOrigin(value, depth: next).derived
        case .systemAccess(let value, _):
            return .unknown(pureOrigin(value, depth: next).paths)
        case .call(_, let arguments):
            return .unknown(ValueOrigin.combine(arguments.map { pureOrigin($0.value, depth: next) }).paths)
        }
    }

    /// The value of a lookup expression, without filters or host callbacks.
    private func pureValue(_ expression: LiquidExpression, depth: Int) -> RuntimeValue? {
        guard depth < 64 else { return nil }
        switch expression {
        case .literal(let value):
            return try? evaluateValue(value)
        case .variable(let name):
            guard !name.string.isEmpty else { return nil }
            return context.getLiteralVariable(name.string)
        case .access(let base, let key, let command):
            if case .variable(let name) = base, name.string.isEmpty { return nil }
            guard let baseValue = pureValue(base, depth: depth + 1), isPlainValue(baseValue) else { return nil }
            switch key {
            case .literal(.string(let name)):
                return evaluateAccessValueWithStringKey(baseValue: baseValue, key: name.string, command: command)
            case .literal(.number(let number, _)):
                return evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: number) ?? Int64.max)
            default:
                guard let keyValue = pureValue(key, depth: depth + 1).map(systemPrimary) else { return nil }
                if let index = keyValue.int64Value { return evaluateAccessValueWithIndex(baseValue: baseValue, index: index) }
                if let name = keyValue.stringValue { return evaluateAccessValueWithStringKey(baseValue: baseValue, key: name) }
                return nil
            }
        default:
            return nil
        }
    }

    private func isPlainValue(_ value: RuntimeValue) -> Bool {
        switch value {
        case .null, .bool, .integer, .number, .string, .array, .object, .record, .range, .safeHTML: return true
        default: return false
        }
    }

    // MARK: Origins through filters

    private static let structuralFilters: Set<String> = [
        "sort", "sort_natural", "reverse", "where", "reject", "uniq", "compact", "concat", "slice",
    ]

    private func filterOrigin(_ filter: Filter, input: RuntimeValue, inputOrigin: ValueOrigin, output: RuntimeValue,
                              _ recorder: OriginRecorder) -> ValueOrigin {
        let name = filter.name.string
        let argumentOrigins = filter.arguments.map { pureOrigin($0) } + filter.namedArguments.map { pureOrigin($0.value) }
        guard filter.isStandard else {
            guard let custom = customFilters[ScalarKey(name)] else { return inputOrigin } // lax: unknown filters pass input
            if let declared = recorder.customFilterOrigin {
                recorder.customFilterOrigin = nil
                return ValueOrigin(declared)
            }
            switch custom.originBehavior {
            case .passthrough: return inputOrigin
            case .derivedFromArguments: return ValueOrigin.combine([inputOrigin] + argumentOrigins)
            case .unknown: return .unknown(ValueOrigin.combine([inputOrigin] + argumentOrigins).paths)
            }
        }
        let input = systemPrimary(input)
        let output = systemPrimary(output)
        switch name {
        case "first", "last":
            if let array = input.arrayValue, !array.isEmpty {
                return inputOrigin.child(index: name == "first" ? 0 : array.count - 1)
            }
            return inputOrigin.derived
        case "default":
            if Self.same(output, input) { return inputOrigin }
            return argumentOrigins.first ?? .none
        case "find":
            guard let array = input.arrayValue else { return inputOrigin.derived }
            if output.isNull { return .none }
            return Self.match([output], in: array, origins: inputOrigin.elementOrigins(count: array.count)).first
                ?? inputOrigin.derived
        case "map":
            guard let array = input.arrayValue, let mapped = output.arrayValue, mapped.count == array.count,
                  case .literal(.string(let key))? = filter.arguments.first else {
                return ValueOrigin.combine([inputOrigin] + argumentOrigins)
            }
            return .elements(inputOrigin.elementOrigins(count: array.count).map { $0.child(key: key.string) })
        default:
            break
        }
        if Self.structuralFilters.contains(name), let outputs = output.arrayValue {
            var candidates: [RuntimeValue] = input.arrayValue ?? []
            var origins = inputOrigin.elementOrigins(count: candidates.count)
            if name == "concat", let argument = filter.arguments.first,
               let extra = pureValue(argument, depth: 0).map(systemPrimary)?.arrayValue {
                candidates += extra
                origins += pureOrigin(argument).elementOrigins(count: extra.count)
            }
            guard !candidates.isEmpty || outputs.isEmpty else { return ValueOrigin.combine([inputOrigin] + argumentOrigins) }
            return .elements(Self.match(outputs, in: candidates, origins: origins))
        }
        return ValueOrigin.combine([inputOrigin] + argumentOrigins)
    }

    /// Element origins for values taken unchanged from `candidates`. Identical
    /// candidates cannot be told apart, so such an element names them all.
    private static func match(_ outputs: [RuntimeValue], in candidates: [RuntimeValue], origins: [ValueOrigin]) -> [ValueOrigin] {
        var buckets: [String: [Int]] = [:]
        for (index, candidate) in candidates.enumerated() { buckets[fingerprint(candidate), default: []].append(index) }
        return outputs.map { output in
            let matches = (buckets[fingerprint(output)] ?? []).filter { same(candidates[$0], output) }
            if matches.count == 1 { return origins[matches[0]] }
            if matches.isEmpty { return .unknown([]) }
            return .oneOf(matches.map { origins[$0] })
        }
    }

    private static func fingerprint(_ value: RuntimeValue) -> String {
        switch value {
        case .null: return "n"
        case .bool(let value): return value ? "t" : "f"
        case .integer(let value): return "i\(value)"
        case .number(let value): return "d\(value)"
        case .string(let value): return "s" + value
        case .array(let values): return "a\(values.count)"
        case .object(let object):
            var key = "o\(object.count)"
            for entry in object.prefix(4) { key += "|" + entry.key + "=" + shallow(entry.value) }
            return key
        case .record(let record):
            var key = "r\(record.count)"
            for name in record.keys.sorted().prefix(4) { key += "|" + name + "=" + shallow(record[name]!) }
            return key
        default: return "x"
        }
    }

    private static func shallow(_ value: RuntimeValue) -> String {
        switch value {
        case .string(let value): return value
        case .integer(let value): return String(value)
        case .number(let value): return String(value)
        case .bool(let value): return value ? "t" : "f"
        default: return "_"
        }
    }

    private static func same(_ left: RuntimeValue, _ right: RuntimeValue) -> Bool {
        switch (left, right) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.integer(let a), .integer(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b || (a.isNaN && b.isNaN)
        case (.string(let a), .string(let b)): return a.utf8.elementsEqual(b.utf8)
        case (.safeHTML(let a), .safeHTML(let b)): return a.value.utf8.elementsEqual(b.value.utf8)
        case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { same($0, $1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.key.utf8.elementsEqual($1.key.utf8) && same($0.value, $1.value) }
        case (.record(let a), .record(let b)):
            return a.count == b.count && a.allSatisfy { entry in b[entry.key].map { same(entry.value, $0) } ?? false }
        case (.range(let a), .range(let b)): return a.start == b.start && a.end == b.end
        default: return false
        }
    }
}

// MARK: - Read sets

internal final class ReadCollector {
    private let limit: Int
    private var count = 0
    private var truncated = false
    private var values: Set<LiquidFieldPath> = []
    private var enumerations: Set<LiquidFieldPath> = []
    private var missing: Set<LiquidFieldPath> = []
    private var partials: Set<String> = []
    private var layouts: Set<String> = []
    private var opaque: Set<LiquidOpaqueRead> = []
    /// Set by `{% layout %}` just before it loads its layout: the next partial
    /// loaded is that layout.
    var expectsLayout = false
    var readsReferenceTime = false
    /// Names bound by a filter context evaluation: reads of them are not
    /// reads of the render's input.
    var shadowed: Set<String> = []

    init(_ options: LiquidReadRecording) { limit = options.maxPaths }

    private func admit<T: Hashable>(_ element: T, into set: inout Set<T>) {
        guard !set.contains(element) else { return }
        guard count < limit else { truncated = true; return }
        set.insert(element)
        count += 1
    }

    func value(_ path: LiquidFieldPath) { if !shadowed.contains(path.root) { admit(path, into: &values) } }
    func enumeration(_ path: LiquidFieldPath) { if !shadowed.contains(path.root) { admit(path, into: &enumerations) } }
    func missing(_ path: LiquidFieldPath) { if !shadowed.contains(path.root) { admit(path, into: &missing) } }
    func partial(_ name: String) {
        admit(name, into: &partials)
        if expectsLayout { expectsLayout = false; admit(name, into: &layouts) }
    }
    func opaque(_ read: LiquidOpaqueRead) { admit(read, into: &opaque) }

    var result: LiquidReadSet {
        LiquidReadSet(values: values, enumerations: enumerations, missing: missing, partials: partials,
                      layouts: layouts, readsReferenceTime: readsReferenceTime, opaque: opaque, isTruncated: truncated)
    }
}

extension Renderer {
    /// Records what a node reads before it renders. Bodies are visited as
    /// their own nodes, so branches not taken and partials not loaded add nothing.
    func noteReads(of node: ASTNode, _ reads: ReadCollector) {
        switch node {
        case .output(let expression, _), .echo(let expression, _):
            noteRead(expression, reads)
        case .if(let condition, _, let branches, _, _):
            noteRead(condition, reads)
            for branch in branches { noteRead(branch.0, reads) }
        case .unless(let condition, _, _, _):
            noteRead(condition, reads)
        case .case(let value, let branches, _):
            noteRead(value, reads)
            for branch in branches { if let expression = branch.expression { noteRead(expression, reads) } }
        case .for(_, let collection, _, _, let params):
            notePassed(collection, reads, enumerates: true)
            for bound in [params.limitExpression, params.offsetExpression].compactMap({ $0 }) { noteRead(bound, reads) }
        case .tablerow(_, let collection, _, let params):
            notePassed(collection, reads, enumerates: true)
            for bound in [params.cols, params.limit, params.offset].compactMap({ $0 }) { noteRead(bound, reads) }
        case .cycle(let group, let items, _):
            if let group { noteRead(group, reads) }
            for item in items { noteRead(item, reads) }
        case .assign(_, let value, _):
            notePassed(value, reads, enumerates: false)
        case .include:
            for expression in node.expressions { notePassed(expression, reads, enumerates: false) }
        case .customTag(let tag):
            // The tag sees its arguments as values; what it reads through its
            // context and what its body renders are recorded where they happen.
            for expression in tag.arguments { noteRead(expression, reads) }
            for argument in tag.namedArguments { noteRead(argument.value, reads) }
            if let partial = tag.partial { noteRead(partial, reads) }
        default:
            break
        }
    }

    /// A value handed on unchanged (assigned, passed to a partial, iterated)
    /// is not read yet: what the receiver reads from it is recorded there.
    private func notePassed(_ expression: LiquidExpression, _ reads: ReadCollector, enumerates: Bool) {
        guard isPlainLookup(expression) else { noteRead(expression, reads); return }
        noteKeys(of: expression, reads)
        if let missing = missingPath(expression) { reads.missing(missing); return }
        noteHost(expression, reads)
        if enumerates { for path in pureOrigin(expression).paths { reads.enumeration(path) } }
    }

    /// Records an expression a filter context evaluates; `bound` names shadow
    /// scope variables for that evaluation and are not input reads.
    func noteContextRead(_ expression: LiquidExpression, bound: some Sequence<String>, _ reads: ReadCollector) {
        let saved = reads.shadowed
        reads.shadowed.formUnion(bound)
        defer { reads.shadowed = saved }
        noteRead(expression, reads)
    }

    private func noteRead(_ expression: LiquidExpression, _ reads: ReadCollector, depth: Int = 0) {
        guard depth < 64 else { return }
        let next = depth + 1
        switch expression {
        case .literal:
            return
        case .variable, .access:
            noteKeys(of: expression, reads)
            if let missing = missingPath(expression) { reads.missing(missing); return }
            noteHost(expression, reads)
            if case .access(let base, .literal(.string(let key)), true) = expression, key.string == "size",
               let value = pureValueForReads(base), value.arrayValue != nil || value.isString == false {
                for path in pureOrigin(base).paths { reads.enumeration(path) }
                return
            }
            for path in pureOrigin(expression).paths { reads.value(path) }
        case .filtered(let base, let filters):
            noteRead(base, reads, depth: next)
            for filter in filters {
                for argument in filter.arguments { noteRead(argument, reads, depth: next) }
                for argument in filter.namedArguments { noteRead(argument.value, reads, depth: next) }
                let name = filter.name.string
                if !filter.isStandard, let custom = customFilters[ScalarKey(name)],
                   !custom.declaresOrigins, custom.originBehavior == .unknown {
                    reads.opaque(.filter(name))
                }
                if name == "date", let input = pureValueForReads(base).map(systemPrimary)?.stringValue {
                    let lowered = input.lowercased()
                    if lowered == "now" || lowered == "today" { reads.readsReferenceTime = true }
                }
            }
        case .binary(let left, _, let right), .range(let left, let right), .unknownCondition(let left, _, let right):
            noteRead(left, reads, depth: next)
            noteRead(right, reads, depth: next)
        case .unary(_, let value), .test(let value, _), .systemAccess(let value, _):
            noteRead(value, reads, depth: next)
        case .call(_, let arguments):
            for argument in arguments { noteRead(argument.value, reads, depth: next) }
        }
    }

    private func isPlainLookup(_ expression: LiquidExpression) -> Bool {
        switch expression {
        case .variable(let name): return !name.string.isEmpty
        case .access(let base, _, _): return isPlainLookup(base)
        default: return false
        }
    }

    /// Bracket keys that are expressions are read in full.
    private func noteKeys(of expression: LiquidExpression, _ reads: ReadCollector) {
        guard case .access(let base, let key, _) = expression else { return }
        noteKeys(of: base, reads)
        if case .literal = key { return }
        noteRead(key, reads)
    }

    /// The path of a lookup whose last key or root does not exist.
    private func missingPath(_ expression: LiquidExpression) -> LiquidFieldPath? {
        switch expression {
        case .variable(let name):
            let root = name.string
            guard !root.isEmpty, context.getLiteralVariable(root) == nil else { return nil }
            guard case .path(let path) = context.origin(ofVariable: root) else { return nil }
            return path
        case .access(let base, .literal(.string(let key)), let command):
            if let inner = missingPath(base) { return inner }
            guard let value = pureValueForReads(base).map(systemPrimary) else { return nil }
            let name = key.string
            switch value {
            case .object, .record:
                guard dictValue(value, forKey: name) == nil else { return nil }
                if command && name == "size" { return nil }
            default:
                return nil
            }
            guard case .path(let path) = pureOrigin(base) else { return nil }
            return path.appending(.key(name))
        case .access(let base, _, _):
            return missingPath(base)
        default:
            return nil
        }
    }

    private func noteHost(_ expression: LiquidExpression, _ reads: ReadCollector) {
        var root = expression
        while case .access(let base, _, _) = root { root = base }
        guard case .variable(let name) = root, let value = context.getLiteralVariable(name.string) else { return }
        switch value {
        case .hostObject, .hostNode, .hostSequence, .hostString, .hostOpaque:
            if case .path(let path) = context.origin(ofVariable: name.string) { reads.opaque(.hostValue(path)) }
        default:
            break
        }
    }

    private func pureValueForReads(_ expression: LiquidExpression) -> RuntimeValue? {
        pureValue(expression, depth: 0)
    }
}

// MARK: - Layouts and embeds (async path only)

extension Renderer {
    /// A layout or embed call site, like an `include`, with its arguments' origins
    /// staged for the scope the partial renders in.
    func enterObservedLayoutCall(_ tag: CustomTagNode) {
        guard let recorder = origins else { return }
        recorder.callSites.append(LiquidSourceRange(template: currentOriginTemplate,
                                                    utf8: tag.location?.span.range ?? 0..<0))
        recorder.beginBindings(with: nil, for: nil, in: self)
        for argument in tag.namedArguments {
            recorder.stageBinding(argument.name, argument.value, share: false, in: self)
        }
    }

    func leaveObservedLayoutCall() {
        guard let recorder = origins else { return }
        recorder.callSites.removeLast()
        recorder.resetBindings()
        recorder.reads?.expectsLayout = false
        context.pendingScopeOrigins = nil
    }
}
