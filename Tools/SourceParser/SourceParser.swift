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
}

struct SPSourceSpan: Sendable {
    let start: SPSourceIndex
    let end: SPSourceIndex

    var range: Range<Int> { start.offset..<end.offset }

    func contains(_ child: SPSourceSpan) -> Bool {
        start.identity === child.start.identity &&
        range.lowerBound <= child.range.lowerBound && child.range.upperBound <= range.upperBound
    }
}

enum SPPhase: String, CaseIterable, Sendable {
    case source, framing, markers, expression, validation, completion
}

struct SPBudget {
    private(set) var work = [Int](repeating: 0, count: SPPhase.allCases.count)
    let checkpoint: (@Sendable (SPPhase, Int) -> Void)?

    // Separate phase counts make repeated traversal visible in receipts.
    mutating func step(_ phase: SPPhase, by amount: Int = 1) throws {
        let index: Int
        switch phase {
        case .source: index = 0
        case .framing: index = 1
        case .markers: index = 2
        case .expression: index = 3
        case .validation: index = 4
        case .completion: index = 5
        }
        let previous = work[index]
        work[index] += amount
        if previous / 256 != work[index] / 256 || previous == 0 {
            checkpoint?(phase, work[index])
            try Task.checkCancellation()
        }
    }
}

struct SPSourceBuffer: Sendable {
    let identity: SPSourceIdentity
    let text: String
    let bytes: [UInt8]
    let lineStarts: [Int]

    init(_ text: String, name: String, limits: LiquidLimits, budget: inout SPBudget) throws {
        try limits.validate()
        try Task.checkCancellation()
        guard text.utf8.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        self.text = text
        self.identity = SPSourceIdentity(name)
        let bytes = Array(text.utf8)
        self.bytes = bytes
        var lines = [0]
        var lower = 0
        while lower < bytes.count {
            let upper = min(lower + 256, bytes.count)
            try budget.step(.source, by: upper - lower)
            for index in lower..<upper where bytes[index] == 10 { lines.append(index + 1) }
            lower = upper
        }
        lineStarts = lines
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

    func line(at offset: Int) -> Int {
        var lower = 0
        var upper = lineStarts.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lineStarts[middle] <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }

    func column(at offset: Int) -> Int {
        bytes[lineStarts[line(at: offset) - 1]..<offset].reduce(1) { count, byte in
            count + ((byte & 0xC0) == 0x80 ? 0 : 1)
        }
    }

    func value(_ range: Range<Int>) -> InlineString {
        InlineString(String(decoding: bytes[range], as: UTF8.self))
    }
}

struct SPOwnedFrame: Sendable {
    let kind: String
    let span: SPSourceSpan
    let body: SPSourceSpan
    let parent: Int?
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
    private var frames: [SPOwnedFrame] = []
    private var markerCursor = 0
    private var marker: (offset: Int, close: Bool)?

    init(_ source: String, mode: LiquidSyntaxMode, name: String = "root",
         limits: LiquidLimits = .default, checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws {
        var budget = SPBudget(checkpoint: checkpoint)
        self.source = try SPSourceBuffer(source, name: name, limits: limits, budget: &budget)
        self.mode = mode
        self.limits = limits
        self.budget = budget
    }

    mutating func parse() throws -> SPResult {
        do { return try project() }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    private mutating func project() throws -> SPResult {
        var nodes: [ASTNode] = []
        var position = 0
        var trimNext = false
        var previousText: Range<Int>?
        while position < source.bytes.count {
            if pair(position, 123, 123) || pair(position, 123, 37) {
                let output = source.bytes[position + 1] == 123
                let framed = try header(at: position, output: output)
                if framed.leftTrim, let previousText {
                    let visible = try trimmed(previousText, left: false, right: true)
                    nodes[nodes.count - 1] = .text(source.value(visible))
                }
                previousText = nil
                if output {
                    _ = try retain("output", framed.full, framed.body)
                    nodes.append(.output(try expression(framed.body), location: location(position)))
                    position = framed.full.upperBound
                    trimNext = framed.rightTrim
                    continue
                }
                let parts = try tagParts(framed.body)
                switch parts.name {
                case "assign", "echo":
                    _ = try retain(parts.name, framed.full, framed.body)
                    nodes.append(try statement(parts, at: position))
                    position = framed.full.upperBound
                    trimNext = framed.rightTrim
                case "liquid":
                    let frame = try retain("liquid", framed.full, parts.rest)
                    nodes.append(.liquid(body: try liquidBody(parts.rest, parent: frame)))
                    position = framed.full.upperBound
                    trimNext = framed.rightTrim
                case "raw", "comment":
                    guard try isBlank(parts.rest, phase: .framing) else {
                        throw SPFailure.unsupported("opaque tag markup", position)
                    }
                    let closing = try opaque(from: framed.full.upperBound, raw: parts.name == "raw")
                    let content = framed.full.upperBound..<closing.full.lowerBound
                    _ = try retain(parts.name, position..<closing.full.upperBound, content)
                    if parts.name == "raw" {
                        let value = try trimmed(content, left: framed.rightTrim, right: closing.leftTrim)
                        nodes.append(.raw(source.value(value)))
                    } else {
                        nodes.append(.comment)
                    }
                    position = closing.full.upperBound
                    trimNext = closing.rightTrim
                case "#":
                    _ = try retain("inline comment", framed.full, framed.body)
                    nodes.append(.comment)
                    position = framed.full.upperBound
                    trimNext = framed.rightTrim
                default:
                    throw SPFailure.unsupported("tag \(parts.name)", position)
                }
            } else {
                let start = position
                repeat {
                    try budget.step(.framing)
                    position += 1
                } while position < source.bytes.count && !pair(position, 123, 123) && !pair(position, 123, 37)
                _ = try retain("text", start..<position, start..<position)
                let visible = try trimmed(start..<position, left: trimNext, right: false)
                nodes.append(.text(source.value(visible)))
                previousText = visible
                trimNext = false
            }
        }

        for frame in frames {
            try budget.step(.validation)
            guard frame.span.contains(frame.body),
                  frame.parent.map({ frames[$0].body.contains(frame.span) }) ?? true else {
                throw SPFailure.invalidOwnership
            }
        }
        let ast = ASTNode.template(nodes)
        try validateTemplate(ast, limits: limits)
        let result = SPResult(template: LiquidTemplate(spAst: ast, original: source.text, mode: mode),
                              source: source, frames: frames, work: budget.work)
        try budget.step(.completion)
        return result
    }

    private func location(_ offset: Int, suppressErrorText: Bool = false) -> RenderLocation {
        RenderLocation(line: source.line(at: offset), suppressErrorText: suppressErrorText, hasOriginalSource: true)
    }

    private mutating func retain(_ kind: String, _ full: Range<Int>, _ body: Range<Int>,
                                 parent: Int? = nil) throws -> Int {
        guard let fullSpan = source.span(full.lowerBound, full.upperBound),
              let bodySpan = source.span(body.lowerBound, body.upperBound),
              fullSpan.contains(bodySpan) else { throw SPFailure.invalidOwnership }
        let id = frames.count
        frames.append(SPOwnedFrame(kind: kind, span: fullSpan, body: bodySpan, parent: parent))
        return id
    }

    private func pair(_ at: Int, _ a: UInt8, _ b: UInt8) -> Bool {
        at + 1 < source.bytes.count && source.bytes[at] == a && source.bytes[at + 1] == b
    }

    private struct Header {
        let full: Range<Int>
        let body: Range<Int>
        let leftTrim: Bool
        let rightTrim: Bool
    }

    private mutating func header(at start: Int, output: Bool) throws -> Header {
        let leftTrim = start + 2 < source.bytes.count && source.bytes[start + 2] == 45
        let bodyStart = start + (leftTrim ? 3 : 2)
        var index = bodyStart
        var quote: UInt8?
        while index < source.bytes.count {
            try budget.step(.framing)
            let byte = source.bytes[index]
            if let active = quote {
                if byte == active { quote = nil }
            } else if byte == 39 || byte == 34 {
                quote = byte
            } else if pair(index, output ? 125 : 37, 125) {
                let trim = index > bodyStart && source.bytes[index - 1] == 45
                return Header(full: start..<(index + 2), body: bodyStart..<(index - (trim ? 1 : 0)),
                              leftTrim: leftTrim, rightTrim: trim)
            } else if pair(index, 123, 123) || pair(index, 123, 37) {
                throw SPFailure.syntax("Ambiguous nested opener", index)
            }
            index += 1
        }
        throw SPFailure.syntax("Unclosed owned frame", start)
    }

    // Opaque data recognizes only structural directives. Internal comment
    // lookahead performs the historical ordering test under the proposed marker policy.
    private mutating func opaque(from start: Int, raw: Bool) throws -> Header {
        var cursor = start
        var depth = 1
        while cursor < source.bytes.count {
            try budget.step(.framing)
            if !raw, pair(cursor, 123, 123), try !commentCloseBeforeWord(at: cursor) {
                throw SPFailure.syntax("Unclosed delimiter '{{'", cursor)
            }
            if pair(cursor, 123, 37) {
                let leftTrim = cursor + 2 < source.bytes.count && source.bytes[cursor + 2] == 45
                let bodyStart = cursor + (leftTrim ? 3 : 2)
                var word = bodyStart
                try skipSpace(&word, end: source.bytes.count, phase: .framing)
                let candidates = raw ? [Self.endraw] : [Self.endcomment, Self.comment, Self.raw]
                if let name = candidates.first(where: { fixed($0, at: word) }) {
                    var end = word + name.count
                    try skipSpace(&end, end: source.bytes.count, phase: .framing)
                    let rightTrim = end < source.bytes.count && source.bytes[end] == 45
                    let delimiter = end + (rightTrim ? 1 : 0)
                    if pair(delimiter, 37, 125) {
                        let frame = Header(full: cursor..<(delimiter + 2), body: bodyStart..<end,
                                           leftTrim: leftTrim, rightTrim: rightTrim)
                        if raw { return frame }
                        if name == Self.endcomment {
                            depth -= 1
                            if depth == 0 { return frame }
                        } else if name == Self.comment {
                            depth += 1
                            guard depth <= limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                        } else {
                            cursor = try opaque(from: frame.full.upperBound, raw: true).full.upperBound
                            continue
                        }
                        cursor = frame.full.upperBound
                        continue
                    }
                    if end > word + name.count || end == source.bytes.count {
                        throw SPFailure.unsupported("opaque directive markup", cursor)
                    }
                }
                if !raw {
                    // A tag-like region in comment data may not authorize a
                    // closing directive through an embedded unowned opener.
                    let inert = try header(at: cursor, output: false)
                    cursor = inert.full.upperBound
                    continue
                }
                // A failed raw sentinel may have traversed a whitespace run.
                // No sentinel begins inside it.
                cursor = word
                continue
            }
            cursor += 1
        }
        throw SPFailure.syntax(raw ? "Unclosed raw block" : "Unclosed comment block", start)
    }

    private static let endcomment = Array("endcomment".utf8)
    private static let comment = Array("comment".utf8)
    private static let raw = Array("raw".utf8)
    private static let endraw = Array("endraw".utf8)

    private func fixed(_ value: [UInt8], at index: Int) -> Bool {
        value.count <= source.bytes.count - index &&
        source.bytes[index..<(index + value.count)].elementsEqual(value)
    }

    private mutating func commentCloseBeforeWord(at query: Int) throws -> Bool {
        if let marker, marker.offset >= query { return marker.close }
        marker = nil
        markerCursor = max(markerCursor, query)
        while markerCursor < source.bytes.count {
            try budget.step(.markers)
            let index = markerCursor
            markerCursor += 1
            if pair(index, 125, 125) {
                marker = (index, true)
                return true
            }
            if source.bytes[index] == 101 && fixed(Self.endcomment, at: index) {
                marker = (index, false)
                return false
            }
        }
        return false
    }

    private mutating func liquidBody(_ body: Range<Int>, parent: Int) throws -> [ASTNode] {
        var start = body.lowerBound
        var index = start
        var quote: UInt8?
        var nodes: [ASTNode] = []
        while index <= body.upperBound {
            try budget.step(.framing)
            if index == body.upperBound || (source.bytes[index] == 10 && quote == nil) {
                let line = start..<index
                if try !isBlank(line, phase: .expression) {
                    let parts = try tagParts(line)
                    if parts.name != "#" {
                        _ = try retain(parts.name, line, parts.rest, parent: parent)
                        nodes.append(try statement(parts, at: start))
                    }
                }
                start = index + 1
            } else {
                let byte = source.bytes[index]
                if let quoteByte = quote {
                    if quoteByte == byte { quote = nil }
                } else if byte == 39 || byte == 34 {
                    quote = byte
                }
            }
            index += 1
        }
        return nodes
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
            guard identifierStart(byte) || (48...57).contains(byte) || byte == 45 else { break }
            // '-' before a closing delimiter was removed during framing.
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

    private mutating func isBlank(_ range: Range<Int>, phase: SPPhase) throws -> Bool {
        var cursor = range.lowerBound
        try skipSpace(&cursor, end: range.upperBound, phase: phase)
        return cursor == range.upperBound
    }

    private mutating func trimmed(_ range: Range<Int>, left: Bool, right: Bool) throws -> Range<Int> {
        var start = range.lowerBound
        var end = range.upperBound
        if left { try skipSpace(&start, end: end, phase: .framing) }
        if right {
            while end > start && isASCIISpace(source.bytes[end - 1]) {
                try budget.step(.framing)
                end -= 1
            }
        }
        return start..<end
    }
}

private func identifierStart(_ byte: UInt8) -> Bool {
    (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
}

private func isASCIISpace(_ byte: UInt8) -> Bool {
    byte == 32 || byte == 9 || byte == 10 || byte == 13
}

