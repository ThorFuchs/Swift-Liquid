// SPDX-License-Identifier: Apache-2.0
// Original-source identity, checked byte spans, invocation budget and assembly support.

import Foundation

final class SPSourceIdentity: Sendable {
    let name: String
    // A harness label is not a logical root or partial identity.
    let diagnosticIdentity: DiagnosticSourceIdentity
    init(_ name: String, diagnosticIdentity: DiagnosticSourceIdentity = .anonymous) {
        self.name = name
        self.diagnosticIdentity = diagnosticIdentity
    }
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
    private var sourceWork = 0
    private var framingWork = 0
    private var markerWork = 0
    private var expressionWork = 0
    private var validationWork = 0
    private var completionWork = 0
    var work: [Int] { [sourceWork, framingWork, markerWork, expressionWork, validationWork, completionWork] }
    private var remaining: Int
    let checkpoint: (@Sendable (SPPhase, Int) -> Void)?

    static func derivedCeiling(bytes: Int) -> Int {
        precondition(bytes >= 0)
        let (scaled, overflow) = bytes.multipliedReportingOverflow(by: 32)
        return overflow || scaled > Int.max - 4096 ? Int.max : scaled + 4096
    }

    init(bytes: Int, ceiling: Int?, checkpoint: (@Sendable (SPPhase, Int) -> Void)?) {
        let derived = Self.derivedCeiling(bytes: bytes)
        remaining = min(ceiling ?? derived, derived)
        self.checkpoint = checkpoint
    }

    mutating func step(_ phase: SPPhase, by amount: Int = 1) throws {
        precondition((1...256).contains(amount))
        guard remaining >= amount else {
            try Task.checkCancellation()
            throw LiquidError.limitExceeded("parseWork")
        }
        let previous: Int
        switch phase {
        case .source: previous = sourceWork; sourceWork += amount
        case .framing: previous = framingWork; framingWork += amount
        case .markers: previous = markerWork; markerWork += amount
        case .expression: previous = expressionWork; expressionWork += amount
        case .validation: previous = validationWork; validationWork += amount
        case .completion: previous = completionWork; completionWork += amount
        }
        // Each counter is bounded by the initial finite ceiling.
        remaining -= amount
        let current = previous + amount
        if previous == 0 || previous / 256 != current / 256 {
            checkpoint?(phase, current)
            try Task.checkCancellation()
        }
    }
}

struct SPSourceBuffer: Sendable {
    // Immutable shared storage: a buffer is copied into every reader, span
    // owner and assembly; one reference keeps each copy to a single retain.
    private final class Storage: Sendable {
        let identity: SPSourceIdentity
        let text: String
        let bytes: [UInt8]
        // Start offset and scalars before it, for each line, in order.
        let lineOffsets: [Int]
        let lineScalars: [Int]
        let blockScalars: [Int]

        init(identity: SPSourceIdentity, text: String, bytes: [UInt8],
             lineOffsets: [Int], lineScalars: [Int], blockScalars: [Int]) {
            self.identity = identity
            self.text = text
            self.bytes = bytes
            self.lineOffsets = lineOffsets
            self.lineScalars = lineScalars
            self.blockScalars = blockScalars
        }
    }

    private let storage: Storage
    var identity: SPSourceIdentity { storage.identity }
    var text: String { storage.text }
    var bytes: [UInt8] { storage.bytes }
    private var blockScalars: [Int] { storage.blockScalars }

    init(_ text: String, name: String, budget: inout SPBudget) throws {
        let identity = SPSourceIdentity(name)
        let byteCount = text.utf8.count
        var bytes: [UInt8] = []
        bytes.reserveCapacity(byteCount)
        var lineOffsets = [0]
        var lineScalars = [0]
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
            if byte == 10 { lineOffsets.append(bytes.count); lineScalars.append(scalars) }
            if bytes.count % 256 == 0 { blocks.append(scalars) }
        }
        storage = Storage(identity: identity, text: text, bytes: bytes,
                          lineOffsets: lineOffsets, lineScalars: lineScalars, blockScalars: blocks)
    }

    // Constructed only from the same-file original-source cursor's indexed result.
    fileprivate init(fusedText: String, identity: SPSourceIdentity, bytes: [UInt8],
                     lineOffsets: [Int], lineScalars: [Int], blockScalars: [Int],
                     budget: inout SPBudget) throws {
        guard lineOffsets.count == lineScalars.count, !lineOffsets.isEmpty,
              lineOffsets[0] == 0, lineScalars[0] == 0 else { throw SPFailure.invalidOwnership }
        // Each indexed line is still charged; the arrays are shared, not copied.
        for _ in lineOffsets.indices { try budget.step(.validation) }
        storage = Storage(identity: identity, text: fusedText, bytes: bytes, lineOffsets: lineOffsets,
                          lineScalars: lineScalars, blockScalars: blockScalars)
    }

    func span(_ lower: Int, _ upper: Int) -> SPSourceSpan? {
        guard isSpan(lower, upper) else { return nil }
        return SPSourceSpan(start: SPSourceIndex(identity: identity, offset: lower),
                            end: SPSourceIndex(identity: identity, offset: upper))
    }

    // Whether span(lower, upper) exists, without building it.
    func isSpan(_ lower: Int, _ upper: Int) -> Bool {
        lower >= 0 && upper >= lower && upper <= bytes.count && boundary(lower) && boundary(upper)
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
        let lineOffsets = storage.lineOffsets
        var upper = lineOffsets.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lineOffsets[middle] <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }

    func column(at offset: Int) -> Int {
        let block = offset / 256
        let count = bytes[(block * 256)..<offset].reduce(blockScalars[block]) { count, byte in
            count + ((byte & 0xC0) == 0x80 ? 0 : 1)
        }
        return 1 + count - storage.lineScalars[line(at: offset) - 1]
    }

    func value(_ range: Range<Int>) -> InlineString {
        InlineString(String(decoding: bytes[range], as: UTF8.self))
    }
}

struct SONativeSourceAdmission {
    let text: String
    let byteCount: Int

    private init(text: String, byteCount: Int) {
        self.text = text
        self.byteCount = byteCount
    }

    static func admit(_ text: String, limit: Int) throws -> SONativeSourceAdmission {
        if let count = text.utf8.withContiguousStorageIfAvailable({ $0.count }) {
            guard count <= limit else { throw LiquidError.limitExceeded("sourceBytes") }
            return SONativeSourceAdmission(text: text, byteCount: count)
        }
        var count = 0
        for _ in text.utf8 {
            if count == limit { throw LiquidError.limitExceeded("sourceBytes") }
            count += 1
            if count.isMultiple(of: 256) { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        return SONativeSourceAdmission(text: text, byteCount: count)
    }
}

// Native S1 cursor: each consumed original-source byte updates structural
// progress and source coordinates together. Lookahead never changes indexes.
struct SONativeCursor {
    let text: String
    let identity: SPSourceIdentity
    let bytes: [UInt8]
    private(set) var position = 0
    private var lineOffsets = [0]
    private var lineScalars = [0]
    private var blockScalars = [0]
    private var scalars = 0
    var budget: SPBudget

    init(_ admission: SONativeSourceAdmission, name: String,
         diagnosticIdentity: DiagnosticSourceIdentity = .anonymous,
         limits: LiquidLimits, budget: inout SPBudget) throws {
        try limits.validate()
        try Task.checkCancellation()
        let text = admission.text
        let count = admission.byteCount
        guard count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var admitted: [UInt8] = []
        admitted.reserveCapacity(count)
        // The borrowed contiguous view cannot escape this closure. Each
        // bounded chunk is charged before copying, as in the scalar path.
        let contiguous = try text.utf8.withContiguousStorageIfAvailable { buffer -> Bool in
            var offset = 0
            while offset < count {
                let amount = min(256, count - offset)
                try budget.step(.source, by: amount)
                admitted.append(contentsOf: buffer[offset..<(offset + amount)])
                offset += amount
            }
            return true
        } ?? false
        if !contiguous {
            var charged = 0
            for byte in text.utf8 {
                if charged == 0 {
                    let amount = min(256, count - admitted.count)
                    try budget.step(.source, by: amount)
                    charged = amount
                }
                charged -= 1
                admitted.append(byte)
            }
        }
        self.text = text
        identity = SPSourceIdentity(name, diagnosticIdentity: diagnosticIdentity)
        bytes = admitted
        self.budget = budget
    }

    var current: UInt8? { position < bytes.count ? bytes[position] : nil }
    func byte(at index: Int) -> UInt8? { index >= 0 && index < bytes.count ? bytes[index] : nil }

    mutating func advance() throws {
        guard let byte = current else { throw SPFailure.invalidOwnership }
        try budget.step(.framing)
        position += 1
        if (byte & 0xC0) != 0x80 { scalars += 1 }
        if byte == 10 { lineOffsets.append(position); lineScalars.append(scalars) }
        if position.isMultiple(of: 256) { blockScalars.append(scalars) }
    }

    // Called after the initial marker charge for a known ordinary byte.
    mutating func advanceOrdinaryRun() throws {
        guard position < bytes.count else { throw SPFailure.invalidOwnership }
        // Find the run's end first: the next `{{` or `{%` opener, or the end
        // of the source. The run always takes at least its first byte.
        let count = bytes.count
        var end = position + 1
        while end < count {
            if bytes[end] == 123 && end + 1 < count {
                let next = bytes[end + 1]
                if next == 123 || next == 37 { break }
            }
            end += 1
        }
        // The same work as charging byte by byte: one framing unit per byte
        // and one marker test per byte that has a successor. Charged in
        // bounded chunks: the run fails on the limit exactly when the
        // byte-by-byte charges would have, with the same error.
        let length = end - position
        try charge(.framing, length)
        try charge(.markers, end < count ? length : length - 1)
        while position < end {
            let byte = bytes[position]
            position += 1
            if (byte & 0xC0) != 0x80 { scalars += 1 }
            if byte == 10 { lineOffsets.append(position); lineScalars.append(scalars) }
            if position.isMultiple(of: 256) { blockScalars.append(scalars) }
        }
    }

    private mutating func charge(_ phase: SPPhase, _ amount: Int) throws {
        var left = amount
        while left > 0 {
            let chunk = min(256, left)
            try budget.step(phase, by: chunk)
            left -= chunk
        }
    }

    func coordinates(at offset: Int) throws -> (line: Int, column: Int) {
        guard offset >= 0, offset <= position,
              offset == bytes.count || (bytes[offset] & 0xC0) != 0x80 else { throw SPFailure.invalidOwnership }
        var lower = 0, upper = lineOffsets.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lineOffsets[middle] <= offset { lower = middle + 1 } else { upper = middle }
        }
        let block = offset / 256
        guard block < blockScalars.count else { throw SPFailure.invalidOwnership }
        let count = bytes[(block * 256)..<offset].reduce(blockScalars[block]) { value, byte in
            value + ((byte & 0xC0) == 0x80 ? 0 : 1)
        }
        return (lower, 1 + count - lineScalars[lower - 1])
    }

    mutating func finish() throws -> SPSourceBuffer {
        guard position == bytes.count else { throw SPFailure.invalidOwnership }
        return try SPSourceBuffer(fusedText: text, identity: identity, bytes: bytes,
                                  lineOffsets: lineOffsets, lineScalars: lineScalars,
                                  blockScalars: blockScalars, budget: &budget)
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

// Retained typed native rejection. No public API exposes this carrier.
// Unmapped diagnostics keep the supplied logical identity, not a fabricated extent.
struct SONativeDiagnostic: Error {
    enum Reason: Sendable {
        case lexical(LexerError)
        case parser(ParserError)
        // The position belongs to the actual numeric source token.
        // The public line/column are the frozen legacy liquid-body
        // presentation, not an original-document source location.
        case liquidLineUnexpectedNumber(value: Double, originalOffset: Int, legacyLine: Int)
    }

    let sourceIdentity: DiagnosticSourceIdentity
    let reason: Reason

    func projected() -> Error {
        switch reason {
        case .lexical(let error): return publicError(error)
        case .parser(let error): return publicError(error)
        case .liquidLineUnexpectedNumber(let value, _, let line):
            return LiquidError.syntax(message: "Unexpected token: \(TokenType.number(value))", line: line, column: 4)
        }
    }
}

enum SPFailure: Error {
    case unsupported(String, Int)
    case syntax(String, Int)
    case invalidOwnership
}

struct SPRecovery: Sendable {
    let diagnostic: String
    let span: SPSourceSpan
}

// Only source-grammar failures are represented here. Cancellation, budget and
// other operational errors remain thrown and cannot become recovery outcomes.
enum SPExpressionOutcome {
    case success(LiquidExpression)
    case recovered(LiquidExpression, [SPRecovery])
    case rejected(SPFailure)
}

// Assembly support has no separate scanner or parser entry point.
// These helpers transfer the native invocation-owned budget.
protocol SPAssemblyContext {
    var source: SPSourceBuffer { get }
    var extensionProfile: LiquidExtensionProfile { get }
    var budget: SPBudget { get set }
    var conditionCheckpoint: (@Sendable (String, Int) -> Void)? { get }
    var recoveryCheckpoint: (@Sendable (String, Int) -> Void)? { get }
}

extension SPAssemblyContext {
    mutating func validateConditionWork(_ expression: LiquidExpression) throws {
        var pending = [expression]
        var visited = 0
        while let item = pending.popLast() {
            if visited.isMultiple(of: 32) {
                conditionCheckpoint?("validation", visited)
                try Task.checkCancellation()
            }
            visited += 1
            try budget.step(.validation)
            switch item {
            case .binary(let left, _, let right), .unknownCondition(let left, _, let right), .range(let left, let right),
                 .access(let left, let right, _):
                pending.append(left)
                pending.append(right)
            case .systemAccess(let value, _):
                guard extensionProfile.isClosedSystem else { throw SPFailure.invalidOwnership }
                pending.append(value)
            case .literal, .variable:
                break
            default:
                throw SPFailure.unsupported("condition expression outside slice", 0)
            }
        }
    }

    /// A tag's or `{% liquid %}` line's bytes without surrounding whitespace.
    func tagSpan(_ range: Range<Int>) -> SourceSpan {
        let bytes = source.bytes
        var lower = max(0, range.lowerBound), upper = min(bytes.count, range.upperBound)
        func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12 }
        while lower < upper, isSpace(bytes[lower]) { lower += 1 }
        while upper > lower, isSpace(bytes[upper - 1]) { upper -= 1 }
        return SourceSpan(lower..<upper)
    }

    func location(_ offset: Int, end: Int? = nil, span: SourceSpan? = nil, suppressErrorText: Bool = false) -> RenderLocation {
        RenderLocation(line: source.line(at: offset), suppressErrorText: suppressErrorText, hasOriginalSource: true,
                       span: span ?? end.map { SourceSpan(offset..<max(offset, $0)) } ?? .unknown)
    }

    typealias TagParts = (name: String, rest: Range<Int>)
    mutating func tagParts(_ range: Range<Int>, rejectionMode: LiquidSyntaxMode? = nil,
                           rejectionDepth: Int = 1) throws -> TagParts {
        var cursor = range.lowerBound
        try skipSpace(&cursor, end: range.upperBound, phase: .expression)
        if cursor < range.upperBound, source.bytes[cursor] == 35 { return ("#", cursor..<range.upperBound) }
        if let mode = rejectionMode {
            if cursor == range.upperBound {
                try budget.step(.expression)
                throw SPFailure.syntax("Unexpected token: %}", cursor)
            }
            if (48...57).contains(source.bytes[cursor]) {
                var probe = cursor
                while probe < range.upperBound && (48...57).contains(source.bytes[probe]) {
                    try budget.step(.expression); probe += 1
                }
                let numericEnd = probe
                try skipSpace(&probe, end: range.upperBound, phase: .expression)
                var simpleTail = probe == range.upperBound
                if !simpleTail && probe > numericEnd {
                    // A nonterminal number followed by ordinary words
                    // still cannot occupy the opening tag-name role.
                    var position = probe
                    while position < range.upperBound {
                        guard let name = try SOFilterNameGrammar.scan(source.bytes[position..<range.upperBound], charge: {
                            try budget.step(.expression)
                        }) else { break }
                        position += name.byteCount
                        if position == range.upperBound { simpleTail = true; break }
                        guard isASCIISpace(source.bytes[position]) else { break }
                        try skipSpace(&position, end: range.upperBound, phase: .expression)
                        if position == range.upperBound { simpleTail = true }
                    }
                }
                if simpleTail {
                    guard let span = source.span(cursor, range.upperBound) else { throw SPFailure.invalidOwnership }
                    var reader = try SPExpressionReader(source: source, span: span, mode: mode,
                        depthLimit: rejectionDepth, budget: budget)
                    defer { budget = reader.budget }
                    try reader.headerUnexpected()
                }
            } else if source.bytes[cursor] == 34 || source.bytes[cursor] == 39 {
                let delimiter = source.bytes[cursor]
                var position = cursor + 1
                while position < range.upperBound {
                    try budget.step(.expression)
                    if source.bytes[position] == delimiter { break }
                    position += 1
                }
                if position < range.upperBound {
                    position += 1
                    try skipSpace(&position, end: range.upperBound, phase: .expression)
                    if position == range.upperBound {
                        guard let span = source.span(cursor, range.upperBound) else { throw SPFailure.invalidOwnership }
                        var reader = try SPExpressionReader(source: source, span: span, mode: mode,
                            depthLimit: rejectionDepth, budget: budget)
                        defer { budget = reader.budget }
                        try reader.headerUnexpected()
                    }
                }
            }
        }
        let name = try identifier(&cursor, end: range.upperBound)
        return (name.string, cursor..<range.upperBound)
    }

    mutating func identifier(_ cursor: inout Int, end: Int) throws -> InlineString {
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

    mutating func skipSpace(_ cursor: inout Int, end: Int, phase: SPPhase) throws {
        while cursor < end && isASCIISpace(source.bytes[cursor]) {
            try budget.step(phase)
            cursor += 1
        }
    }

}

// Historical projector; not a production integration component.
func identifierStart(_ byte: UInt8) -> Bool {
    SOFilterNameGrammar.identifierStart(byte)
}

func isASCIISpace(_ byte: UInt8) -> Bool {
    byte == 32 || byte == 9 || byte == 10 || byte == 13
}

