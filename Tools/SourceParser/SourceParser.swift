// SPDX-License-Identifier: Apache-2.0
// Experimental same-module qualification code. Outside the SwiftPM targets.

import Foundation

final class SPSourceIdentity: Sendable {
    let name: String
    init(_ name: String) { self.name = name }
}

struct SPSourceIndex: Sendable {
    let identity: SPSourceIdentity
    let offset: Int

    fileprivate init(identity: SPSourceIdentity, offset: Int) {
        self.identity = identity
        self.offset = offset
    }
}

struct SPSourceSpan: Sendable {
    let start: SPSourceIndex
    let end: SPSourceIndex

    fileprivate init(start: SPSourceIndex, end: SPSourceIndex) {
        self.start = start
        self.end = end
    }

    var range: Range<Int> { start.offset..<end.offset }

    func contains(_ child: SPSourceSpan) -> Bool {
        start.identity === child.start.identity &&
        range.lowerBound <= child.range.lowerBound && child.range.upperBound <= range.upperBound
    }
}

enum SPPhase: Int, CaseIterable, Sendable {
    case source, framing, markers, expression, validation, completion

    var label: String {
        switch self {
        case .source: "source"
        case .framing: "framing"
        case .markers: "markers"
        case .expression: "expression"
        case .validation: "validation"
        case .completion: "completion"
        }
    }
}

struct SPBudget {
    private(set) var work = [Int](repeating: 0, count: SPPhase.allCases.count)
    private var remaining: Int
    let checkpoint: (@Sendable (SPPhase, Int) -> Void)?

    init(bytes: Int, ceiling: Int?, checkpoint: (@Sendable (SPPhase, Int) -> Void)?) {
        let (scaled, overflow) = bytes.multipliedReportingOverflow(by: 32)
        let derived = overflow || scaled > Int.max - 4096 ? Int.max : scaled + 4096
        remaining = min(ceiling ?? derived, derived)
        self.checkpoint = checkpoint
    }

    mutating func step(_ phase: SPPhase, by amount: Int = 1) throws {
        precondition((1...256).contains(amount))
        guard remaining >= amount else {
            try Task.checkCancellation()
            throw LiquidError.limitExceeded("parseWork")
        }
        let index = phase.rawValue
        let previous = work[index]
        remaining -= amount
        // The sum of all counters cannot exceed the initial finite ceiling.
        work[index] = previous + amount
        if previous == 0 || previous / 256 != work[index] / 256 {
            checkpoint?(phase, work[index])
            try Task.checkCancellation()
        }
    }
}

struct SPSourceBuffer: Sendable {
    private struct Line: Sendable {
        let offset: Int
        let scalars: Int
    }

    let identity: SPSourceIdentity
    let text: String
    let bytes: [UInt8]
    private let lines: [Line]
    private let blockScalars: [Int]

    init(_ text: String, name: String, budget: inout SPBudget) throws {
        identity = SPSourceIdentity(name)
        self.text = text
        let byteCount = text.utf8.count
        var bytes: [UInt8] = []
        bytes.reserveCapacity(byteCount)
        var lines = [Line(offset: 0, scalars: 0)]
        var blocks = [0]
        var scalars = 0
        var charged = 0
        for byte in text.utf8 {
            if charged == 0 {
                let amount = min(256, byteCount - bytes.count)
                try budget.step(.source, by: amount)
                charged = amount
            }
            charged -= 1
            bytes.append(byte)
            if (byte & 0xC0) != 0x80 { scalars += 1 }
            if byte == 10 { lines.append(Line(offset: bytes.count, scalars: scalars)) }
            if bytes.count % 256 == 0 { blocks.append(scalars) }
        }
        self.bytes = bytes
        self.lines = lines
        blockScalars = blocks
    }

    func span(_ lower: Int, _ upper: Int) -> SPSourceSpan? {
        guard lower >= 0, upper >= lower, upper <= bytes.count,
              boundary(lower), boundary(upper) else { return nil }
        return SPSourceSpan(start: SPSourceIndex(identity: identity, offset: lower),
                            end: SPSourceIndex(identity: identity, offset: upper))
    }

    private func boundary(_ offset: Int) -> Bool {
        offset == bytes.count || (bytes[offset] & 0xC0) != 0x80
    }

    func cursor(in span: SPSourceSpan) throws -> SPBoundedCursor {
        guard span.start.identity === identity else { throw SPFailure.invalidOwnership }
        return SPBoundedCursor(source: self, span: span)
    }

    func line(at offset: Int) -> Int {
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lines[middle].offset <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }

    func column(at offset: Int) -> Int {
        let block = offset / 256
        let count = bytes[(block * 256)..<offset].reduce(blockScalars[block]) { count, byte in
            count + ((byte & 0xC0) == 0x80 ? 0 : 1)
        }
        return 1 + count - lines[line(at: offset) - 1].scalars
    }

    func value(_ range: Range<Int>) -> InlineString {
        InlineString(String(decoding: bytes[range], as: UTF8.self))
    }
}

struct SPBoundedCursor {
    let source: SPSourceBuffer
    let span: SPSourceSpan
    private(set) var offset: Int

    fileprivate init(source: SPSourceBuffer, span: SPSourceSpan) {
        self.source = source
        self.span = span
        offset = span.start.offset
    }

    var current: UInt8? { offset < span.end.offset ? source.bytes[offset] : nil }

    mutating func advance() throws {
        guard current != nil else { throw SPFailure.invalidOwnership }
        offset += 1
    }

    mutating func advance(to next: Int) throws {
        guard next >= offset && next <= span.end.offset else { throw SPFailure.invalidOwnership }
        offset = next
    }
}

struct SPOwnedFrame: Sendable {
    let kind: String
    let span: SPSourceSpan
    let body: SPSourceSpan
    let parent: Int?
    let executable: Bool
}

enum SPFailure: Error {
    case unsupported(String, Int)
    case syntax(String, Int)
    case invalidOwnership
}

struct SPResult {
    let template: LiquidTemplate
    let source: SPSourceBuffer
    let frames: [SPOwnedFrame]
    let work: [Int]
}

extension LiquidTemplate {
    fileprivate init(spAst: ASTNode, original: String, mode: LiquidSyntaxMode) {
        self.ast = spAst
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = .standard
    }
}

struct SPParser {
    private let source: SPSourceBuffer
    private let mode: LiquidSyntaxMode
    private let limits: LiquidLimits
    private var budget: SPBudget
    private let policy: SPCommentPolicy
    private let afterCompletion: (@Sendable () -> Void)?
    var observedWork: [Int] { budget.work }

    init(_ source: String, mode: LiquidSyntaxMode, name: String = "root",
         limits: LiquidLimits = .default, policy: SPCommentPolicy = .compatibility,
         workCeiling: Int? = nil, afterCompletion: (@Sendable () -> Void)? = nil,
         checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws {
        try limits.validate()
        try Task.checkCancellation()
        let size = source.utf8.count
        guard size <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var budget = SPBudget(bytes: size, ceiling: workCeiling, checkpoint: checkpoint)
        self.source = try SPSourceBuffer(source, name: name, budget: &budget)
        self.mode = mode
        self.limits = limits
        self.policy = policy
        self.afterCompletion = afterCompletion
        self.budget = budget
    }

    mutating func parse() throws -> SPResult {
        do { return try project() }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    mutating func frame() throws -> SPFramedDocument {
        var framer = SPFramer(source: source, policy: policy, maxDepth: limits.nestingDepth, budget: budget)
        defer { budget = framer.budget }
        return try framer.frame()
    }

    private mutating func project() throws -> SPResult {
        let document = try frame()
        var nodes: [ASTNode] = []
        var statements: [ASTNode] = []
        var liquidParent: Int?
        for part in document.parts {
            try budget.step(.validation)
            let frame = document.frames[part.frame]
            if let parent = liquidParent, frame.parent != parent {
                nodes.append(.liquid(body: statements))
                statements.removeAll()
                liquidParent = nil
            }
            let body = frame.body.range
            let opening = frame.span.start.offset
            switch part.kind {
            case .text:
                nodes.append(.text(source.value(part.visible ?? body)))
            case .raw:
                nodes.append(.raw(source.value(part.visible ?? body)))
            case .opaque:
                if liquidParent == nil { nodes.append(.comment) }
            case .output:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                nodes.append(.output(try expression(body), location: location(opening)))
            case .tag, .statement:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                let parts = try tagParts(body)
                let node = try statement(parts, at: opening)
                if liquidParent != nil { statements.append(node) } else { nodes.append(node) }
            case .liquid:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                liquidParent = part.frame
            }
        }
        if liquidParent != nil { nodes.append(.liquid(body: statements)) }
        let ast = ASTNode.template(nodes)
        try validateTemplate(ast, limits: limits)
        try budget.step(.completion)
        afterCompletion?()
        return SPResult(template: LiquidTemplate(spAst: ast, original: source.text, mode: mode),
                        source: source, frames: document.frames, work: budget.work)
    }

    private func location(_ offset: Int, suppressErrorText: Bool = false) -> RenderLocation {
        RenderLocation(line: source.line(at: offset), suppressErrorText: suppressErrorText, hasOriginalSource: true)
    }

    private typealias TagParts = (name: String, rest: Range<Int>)
    private mutating func tagParts(_ range: Range<Int>) throws -> TagParts {
        var cursor = range.lowerBound
        try skipSpace(&cursor, end: range.upperBound, phase: .expression)
        if cursor < range.upperBound, source.bytes[cursor] == 35 { return ("#", cursor..<range.upperBound) }
        let name = try identifier(&cursor, end: range.upperBound)
        return (name.string, cursor..<range.upperBound)
    }

    private mutating func statement(_ parts: TagParts, at position: Int) throws -> ASTNode {
        switch parts.name {
        case "assign":
            var cursor = parts.rest.lowerBound
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            let name = try identifier(&cursor, end: parts.rest.upperBound)
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            guard cursor < parts.rest.upperBound, source.bytes[cursor] == 61 else {
                throw SPFailure.syntax("Expected assignment '='", cursor)
            }
            return .assign(variable: name, value: try expression((cursor + 1)..<parts.rest.upperBound),
                           location: location(position, suppressErrorText: mode != .strict2))
        case "echo":
            return .echo(expression: try expression(parts.rest), location: location(position))
        default:
            throw SPFailure.unsupported("liquid statement \(parts.name)", position)
        }
    }

    private mutating func expression(_ range: Range<Int>) throws -> LiquidExpression {
        var index = range.lowerBound
        let end = range.upperBound
        let base = try primary(&index, end: end)
        var filters: [Filter] = []
        while index < end {
            guard source.bytes[index] == 124 else { throw SPFailure.unsupported("expression suffix", index) }
            try budget.step(.expression)
            index += 1
            try skipSpace(&index, end: end, phase: .expression)
            let name = try identifier(&index, end: end)
            try skipSpace(&index, end: end, phase: .expression)
            var arguments: [LiquidExpression] = []
            if index < end, source.bytes[index] == 58 {
                repeat {
                    try budget.step(.expression)
                    index += 1
                    arguments.append(try primary(&index, end: end))
                } while index < end && source.bytes[index] == 44
            }
            filters.append(Filter(name: name, arguments: arguments))
        }
        return filters.isEmpty ? base : .filtered(expr: base, filters: filters)
    }

    private mutating func primary(_ cursor: inout Int, end: Int) throws -> LiquidExpression {
        try skipSpace(&cursor, end: end, phase: .expression)
        guard cursor < end else { throw SPFailure.syntax("Expected expression", cursor) }
        let first = source.bytes[cursor]
        var value: LiquidExpression
        if first == 39 || first == 34 {
            cursor += 1
            let start = cursor
            while cursor < end && source.bytes[cursor] != first {
                try budget.step(.expression)
                cursor += 1
            }
            guard cursor < end else { throw SPFailure.syntax("Unclosed literal", start - 1) }
            value = .literal(.string(source.value(start..<cursor)))
            cursor += 1
        } else {
            let name = try identifier(&cursor, end: end)
            switch name.string {
            case "true": value = .literal(.boolean(true))
            case "false": value = .literal(.boolean(false))
            case "nil", "null": value = .literal(.null)
            case "empty", "blank": throw SPFailure.unsupported("special literal", cursor)
            default: value = .variable(name)
            }
        }
        var depth = 0
        while cursor < end && source.bytes[cursor] == 46 {
            try budget.step(.expression)
            depth += 1
            guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            cursor += 1
            let key = try identifier(&cursor, end: end)
            value = .access(expr: value, key: .literal(.string(key)), command: true)
        }
        try skipSpace(&cursor, end: end, phase: .expression)
        return value
    }

    private mutating func identifier(_ cursor: inout Int, end: Int) throws -> InlineString {
        let start = cursor
        guard cursor < end, identifierStart(source.bytes[cursor]) else {
            throw SPFailure.unsupported("identifier or primary outside slice", cursor)
        }
        while cursor < end {
            let byte = source.bytes[cursor]
            let internalDash = byte == 45 && end - cursor > 1 && identifierStart(source.bytes[cursor + 1])
            guard identifierStart(byte) || (48...57).contains(byte) || internalDash else { break }
            try budget.step(.expression)
            cursor += 1
        }
        return source.value(start..<cursor)
    }

    private mutating func skipSpace(_ cursor: inout Int, end: Int, phase: SPPhase) throws {
        while cursor < end && isASCIISpace(source.bytes[cursor]) {
            try budget.step(phase)
            cursor += 1
        }
    }


}

func identifierStart(_ byte: UInt8) -> Bool {
    (65...90).contains(byte) || (97...122).contains(byte) || byte == 95 || byte >= 128
}

func isASCIISpace(_ byte: UInt8) -> Bool {
    byte == 32 || byte == 9 || byte == 10 || byte == 13
}

