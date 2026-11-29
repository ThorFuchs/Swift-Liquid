// SPDX-License-Identifier: Apache-2.0
// Internal experiment outside the production package targets.

enum SPCommentPolicy {
    case compatibility
    case structural
}

enum SPPartKind {
    case text, output, tag, raw, opaque, liquid, statement
}

struct SPPart {
    let kind: SPPartKind
    let frame: Int
    var visible: Range<Int>? = nil
}

struct SPFramedDocument {
    let frames: [SPOwnedFrame]
    let parts: [SPPart]
}

struct SPFramer {
    let source: SPSourceBuffer
    let policy: SPCommentPolicy
    let maxDepth: Int
    var budget: SPBudget
    private var ledger: [SPOwnedFrame?] = []
    private var parts: [SPPart] = []
    private var markerCursor = 0
    private var marker: (offset: Int, close: Bool)?

    init(source: SPSourceBuffer, policy: SPCommentPolicy, maxDepth: Int, budget: SPBudget) {
        self.source = source
        self.policy = policy
        self.maxDepth = maxDepth
        self.budget = budget
    }

    mutating func frame() throws -> SPFramedDocument {
        let end = source.bytes.count
        guard let whole = source.span(0, end) else { throw SPFailure.invalidOwnership }
        var cursor = try source.cursor(in: whole)
        var trimNext = false
        while cursor.offset < end {
            let start = cursor.offset
            if pair(start, 123, 123) || pair(start, 123, 37) {
                let output = pair(start, 123, 123)
                let tag = output ? nil : try name(at: openingBody(start), end: end)
                let header = try header(at: start, output: output, name: tag?.word, end: end)
                if header.leftTrim, parts.last?.kind == .text, let visible = parts.last?.visible {
                    parts[parts.count - 1].visible = try trim(visible, left: false, right: true)
                }
                let index = try reserve()
                var next = header.full.upperBound
                trimNext = header.rightTrim
                switch tag?.word {
                case "raw", "comment", "doc":
                    let word = tag!.word
                    if word == "doc", !header.body.isEmpty, try !blank(tag!.end..<header.body.upperBound) {
                        throw SPFailure.syntax("Syntax Error in 'doc' - Valid syntax: {% doc %}{% enddoc %}", start)
                    }
                    let close = try opaque(header, word: word, parent: index)
                    let body = header.full.upperBound..<close.full.lowerBound
                    try seal(index, kind: word, full: start..<close.full.upperBound, body: body)
                    let visible = word == "raw" ? try trim(body, left: header.rightTrim, right: close.leftTrim) : nil
                    parts.append(SPPart(kind: word == "raw" ? .raw : .opaque, frame: index, visible: visible))
                    next = close.full.upperBound
                    trimNext = close.rightTrim
                case "#":
                    try seal(index, kind: "inline comment", full: header.full, body: header.body)
                    parts.append(SPPart(kind: .opaque, frame: index))
                case "liquid":
                    let body = tag!.end..<header.body.upperBound
                    try seal(index, kind: "liquid", full: header.full, body: body, executable: true)
                    parts.append(SPPart(kind: .liquid, frame: index))
                    try liquid(body, parent: index)
                case "endraw", "endcomment", "enddoc":
                    throw SPFailure.syntax("Unexpected closing directive", start)
                default:
                    let kind = output ? "output" : tag?.word ?? "tag"
                    try seal(index, kind: kind, full: header.full, body: header.body, executable: true)
                    try addQuotes(header.quotes, parent: index)
                    parts.append(SPPart(kind: output ? .output : .tag, frame: index))
                }
                try cursor.advance(to: next)
            } else {
                repeat {
                    try budget.step(.framing)
                    try cursor.advance()
                } while cursor.offset < end && !pair(cursor.offset, 123, 123) && !pair(cursor.offset, 123, 37)
                let full = start..<cursor.offset
                let index = try reserve()
                try seal(index, kind: "text", full: full, body: full)
                parts.append(SPPart(kind: .text, frame: index, visible: try trim(full, left: trimNext, right: false)))
                trimNext = false
            }
        }
        return SPFramedDocument(frames: try validate(), parts: parts)
    }

    private mutating func reserve() throws -> Int {
        try budget.step(.framing)
        let position = ledger.count
        ledger.append(nil)
        return position
    }

    private mutating func seal(_ index: Int, kind: String, full: Range<Int>, body: Range<Int>,
                               parent: Int? = nil, executable: Bool = false) throws {
        guard ledger.indices.contains(index), ledger[index] == nil,
              let span = source.span(full.lowerBound, full.upperBound),
              let content = source.span(body.lowerBound, body.upperBound), span.contains(content) else {
            throw SPFailure.invalidOwnership
        }
        ledger[index] = SPOwnedFrame(kind: kind, span: span, body: content, parent: parent, executable: executable)
    }

    private mutating func validate() throws -> [SPOwnedFrame] {
        var result: [SPOwnedFrame] = []
        var siblingEnds: [Int: Int] = [:]
        for entry in ledger {
            try budget.step(.validation)
            guard let frame = entry else { throw SPFailure.invalidOwnership }
            let parent = frame.parent ?? -1
            if parent >= 0 {
                guard parent < result.count, result[parent].body.contains(frame.span),
                      !frame.executable || result[parent].kind == "liquid" && result[parent].executable else {
                    throw SPFailure.invalidOwnership
                }
            }
            guard siblingEnds[parent, default: 0] <= frame.span.start.offset else {
                throw SPFailure.invalidOwnership
            }
            siblingEnds[parent] = frame.span.end.offset
            result.append(frame)
        }
        return result
    }

    private struct Header {
        let full: Range<Int>
        let body: Range<Int>
        let leftTrim: Bool
        let rightTrim: Bool
        var quotes: [Range<Int>] = []
    }

    private struct Name {
        let word: String
        let start: Int
        let end: Int
    }

    private func pair(_ i: Int, _ a: UInt8, _ b: UInt8, before end: Int? = nil) -> Bool {
        let limit = end ?? source.bytes.count
        return i < limit && limit - i >= 2 && source.bytes[i] == a && source.bytes[i + 1] == b
    }

    private func openingBody(_ start: Int) -> Int {
        let body = start + 2
        return body < source.bytes.count && source.bytes[body] == 45 ? body + 1 : body
    }

    private mutating func name(at lower: Int, end: Int, stopAtLF: Bool = false) throws -> Name? {
        var start = lower
        while start < end && isASCIISpace(source.bytes[start]) {
            if stopAtLF && source.bytes[start] == 10 { return nil }
            try budget.step(.framing)
            start += 1
        }
        guard start < end else { return nil }
        if source.bytes[start] == 35 { return Name(word: "#", start: start, end: start + 1) }
        guard identifierStart(source.bytes[start]) else { return nil }
        var pos = start
        while pos < end {
            let byte = source.bytes[pos]
            let dash = byte == 45 && end - pos > 1 && identifierStart(source.bytes[pos + 1])
            guard identifierStart(byte) || (48...57).contains(byte) || dash else { break }
            try budget.step(.framing)
            pos += 1
        }
        return Name(word: source.value(start..<pos).string, start: start, end: pos)
    }

    private mutating func header(at start: Int, output: Bool, name: String?, end: Int) throws -> Header {
        let lower = openingBody(start)
        guard let owned = source.span(lower, end) else { throw SPFailure.invalidOwnership }
        var cursor = try source.cursor(in: owned)
        var quote: (start: Int, byte: UInt8)?
        var quotes: [Range<Int>] = []
        let opaqueHeader = name == "#" || name == "comment" || name == "raw"
        var inlineLine = false
        var atLineStart = false
        var liquidComments = 0
        while let byte = cursor.current {
            try budget.step(.framing)
            let index = cursor.offset
            if let active = quote {
                if byte == active.byte {
                    quotes.append(active.start..<(index + 1))
                    quote = nil
                }
            } else if pair(index, output ? 125 : 37, 125, before: end) {
                let trim = index > lower && source.bytes[index - 1] == 45
                return Header(full: start..<(index + 2), body: lower..<(index - (trim ? 1 : 0)),
                              leftTrim: lower - start == 3, rightTrim: trim, quotes: quotes)
            } else if name == "liquid" && byte == 10 {
                inlineLine = false
                atLineStart = true
            } else if name == "liquid" && atLineStart && !isASCIISpace(byte) {
                atLineStart = false
                let lineTag = try self.name(at: index, end: end, stopAtLF: true)?.word
                if lineTag == "comment" {
                    guard liquidComments < maxDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    liquidComments += 1
                    inlineLine = true
                } else if lineTag == "endcomment" && liquidComments > 0 {
                    liquidComments -= 1
                    inlineLine = true
                } else {
                    inlineLine = liquidComments > 0 || lineTag == "#"
                    if !inlineLine && (byte == 39 || byte == 34) { quote = (index, byte) }
                    if !inlineLine && (pair(index, 123, 123, before: end) || pair(index, 123, 37, before: end)) {
                        throw SPFailure.syntax("Ambiguous nested opener", index)
                    }
                }
            } else if !opaqueHeader && !inlineLine && liquidComments == 0 {
                if byte == 39 || byte == 34 {
                    quote = (index, byte)
                } else if pair(index, 123, 123, before: end) || pair(index, 123, 37, before: end) {
                    throw SPFailure.syntax("Ambiguous nested opener", index)
                }
                if !isASCIISpace(byte) { atLineStart = false }
            }
            try cursor.advance()
        }
        throw SPFailure.syntax("Unclosed owned frame", start)
    }

    private mutating func addQuotes(_ quotes: [Range<Int>], parent: Int) throws {
        for quote in quotes {
            let index = try reserve()
            try seal(index, kind: "quoted", full: quote, body: (quote.lowerBound + 1)..<(quote.upperBound - 1), parent: parent)
        }
    }

    private struct Block {
        let word: String
        let opening: Header
        let index: Int
    }

    // Actual directives alone change depth. A compatibility guard can veto a
    // parse, but its cached marker never moves the framing cursor.
    private mutating func opaque(_ initial: Header, word: String, parent: Int) throws -> Header {
        let end = source.bytes.count
        var blocks = [Block(word: word, opening: initial, index: parent)]
        var cursor = initial.full.upperBound
        var apparentOutput = false
        while cursor < end {
            try budget.step(.framing)
            let active = blocks[blocks.count - 1]
            if active.word == "comment" && pair(cursor, 123, 123) {
                if policy == .compatibility, try !guardAllowsOutput(at: cursor) {
                    throw SPFailure.syntax("Unclosed delimiter '{{'", cursor)
                }
                apparentOutput = true
                cursor += 1
                continue
            }
            if active.word == "comment" && apparentOutput {
                let byte = source.bytes[cursor]
                if byte == 39 || byte == 34 {
                    let lower = cursor
                    cursor += 1
                    while cursor < end && source.bytes[cursor] != byte {
                        try budget.step(.framing)
                        cursor += 1
                    }
                    guard cursor < end else { throw SPFailure.syntax("Unclosed quoted comment text", lower) }
                    cursor += 1
                    try addQuotes([lower..<cursor], parent: active.index)
                    continue
                }
                if pair(cursor, 125, 125) { apparentOutput = false }
            }
            guard pair(cursor, 123, 37) else { cursor += 1; continue }
            let tagStart = cursor
            let lower = openingBody(cursor)
            guard let tag = try name(at: lower, end: end) else {
                cursor = lower
                continue
            }
            let isClose = tag.word == "end" + active.word
            if active.word == "doc" && tag.word == "doc" {
                throw SPFailure.syntax("Syntax Error in 'doc' - Nested doc tags are not allowed", tagStart)
            }
            if isClose || (active.word == "comment" && (tag.word == "comment" || tag.word == "raw")) {
                let directive = try opaqueDirective(at: tagStart, after: tag.end, end: end)
                apparentOutput = false
                cursor = directive.full.upperBound
                if isClose {
                    blocks.removeLast()
                    if blocks.isEmpty { return directive }
                    let body = active.opening.full.upperBound..<directive.full.lowerBound
                    try seal(active.index, kind: active.word, full: active.opening.full.lowerBound..<cursor,
                             body: body, parent: blocks.last!.index)
                } else {
                    guard blocks.count < maxDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    let slot = try reserve()
                    blocks.append(Block(word: tag.word, opening: directive, index: slot))
                }
            } else if active.word == "comment" {
                // An unrelated owned tag is inert here. Its quoted bytes
                // cannot be mistaken for a closing comment directive.
                let inactive = try header(at: tagStart, output: false, name: tag.word, end: end)
                let slot = try reserve()
                try seal(slot, kind: "inert tag", full: inactive.full, body: inactive.body, parent: active.index)
                try addQuotes(inactive.quotes, parent: slot)
                cursor = inactive.full.upperBound
            } else {
                // No relevant directive starts in the consumed name.
                cursor = tag.end
            }
        }
        let active = blocks.last!
        throw SPFailure.syntax("'\(active.word)' tag was never closed", active.opening.full.lowerBound)
    }

    private mutating func opaqueDirective(at start: Int, after name: Int, end: Int) throws -> Header {
        let lower = openingBody(start)
        var cursor = name
        while cursor < end {
            try budget.step(.framing)
            if pair(cursor, 37, 125) {
                let trim = cursor > lower && source.bytes[cursor - 1] == 45
                return Header(full: start..<(cursor + 2), body: lower..<(cursor - (trim ? 1 : 0)),
                              leftTrim: lower - start == 3, rightTrim: trim)
            }
            if pair(cursor, 123, 37) {
                throw SPFailure.syntax("Ambiguous nested directive", cursor)
            }
            cursor += 1
        }
        throw SPFailure.syntax("Unclosed opaque directive", start)
    }

    private static let endcomment = Array("endcomment".utf8)

    private mutating func guardAllowsOutput(at query: Int) throws -> Bool {
        if let marker, marker.offset >= query { return marker.close }
        marker = nil
        markerCursor = max(markerCursor, query)
        let end = source.bytes.count
        while markerCursor < end {
            try budget.step(.markers)
            let index = markerCursor
            markerCursor += 1
            if pair(index, 125, 125) {
                marker = (index, true)
                return true
            }
            if source.bytes[index] == 101 && end - index >= Self.endcomment.count &&
                source.bytes[index..<(index + Self.endcomment.count)].elementsEqual(Self.endcomment) {
                marker = (index, false)
                return false
            }
        }
        return false
    }

    private mutating func liquid(_ body: Range<Int>, parent: Int) throws {
        let end = body.upperBound
        var start = body.lowerBound
        var comments: [(slot: Int, line: Range<Int>, parent: Int)] = []
        while start < end {
            let lineBoundedTag = try name(at: start, end: end, stopAtLF: true)
            let inert = !comments.isEmpty || lineBoundedTag?.word == "#"
            var cursor = start
            var quote: (start: Int, byte: UInt8)?
            var quotes: [Range<Int>] = []
            while cursor < end {
                try budget.step(.framing)
                let byte = source.bytes[cursor]
                if let active = quote {
                    if byte == active.byte { quotes.append(active.start..<(cursor + 1)); quote = nil }
                } else if byte == 10 { break }
                else if !inert && (byte == 39 || byte == 34) { quote = (cursor, byte) }
                cursor += 1
            }
            let line = start..<cursor
            let next = cursor < end ? cursor + 1 : end
            if let tag = lineBoundedTag {
                if tag.word == "comment" {
                    guard comments.count < maxDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    comments.append((try reserve(), line, comments.last?.slot ?? parent))
                } else if tag.word == "endcomment" {
                    guard let block = comments.popLast() else { throw SPFailure.syntax("Unexpected endcomment", tag.start) }
                    try seal(block.slot, kind: "comment", full: block.line.lowerBound..<cursor,
                             body: block.line.upperBound..<start, parent: block.parent)
                } else if comments.isEmpty {
                    let slot = try reserve()
                    if tag.word == "#" {
                        try seal(slot, kind: "inline comment", full: line, body: line, parent: parent)
                    } else {
                        try seal(slot, kind: tag.word, full: line, body: line, parent: parent, executable: true)
                        try addQuotes(quotes, parent: slot)
                        parts.append(SPPart(kind: .statement, frame: slot))
                    }
                }
            } else if comments.isEmpty, try !blank(line) {
                throw SPFailure.unsupported("liquid statement", start)
            }
            start = next
        }
        if let block = comments.last { throw SPFailure.syntax("'comment' tag was never closed", block.line.lowerBound) }
    }

    private mutating func skipSpace(_ start: inout Int, end: Int) throws {
        while start < end && isASCIISpace(source.bytes[start]) {
            try budget.step(.framing)
            start += 1
        }
    }

    private mutating func blank(_ range: Range<Int>) throws -> Bool {
        var start = range.lowerBound
        try skipSpace(&start, end: range.upperBound)
        return start == range.upperBound
    }

    private mutating func trim(_ range: Range<Int>, left: Bool, right: Bool) throws -> Range<Int> {
        var start = range.lowerBound
        var end = range.upperBound
        if left {
            while start < end {
                try budget.step(.framing)
                let scalar = scalar(at: start)
                guard trimSpace(scalar.value) else { break }
                start += scalar.width
            }
        }
        if right {
            while end > start {
                try budget.step(.framing)
                var previous = end - 1
                while (source.bytes[previous] & 0xC0) == 0x80 { previous -= 1 }
                guard trimSpace(scalar(at: previous).value) else { break }
                end = previous
            }
        }
        return start..<end
    }

    private func scalar(at start: Int) -> (value: UInt32, width: Int) {
        let first = source.bytes[start]
        if first < 128 { return (UInt32(first), 1) }
        let width = first < 224 ? 2 : (first < 240 ? 3 : 4)
        var value = UInt32(first & (0x7F >> width))
        for index in 1..<width { value = (value << 6) | UInt32(source.bytes[start + index] & 0x3F) }
        return (value, width)
    }

    private func trimSpace(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 9...13, 32, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            true
        default: false
        }
    }
}
