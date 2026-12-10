// SPDX-License-Identifier: Apache-2.0
// Experimental same-module qualification code. Outside the SwiftPM targets.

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

    // Constructed only from the same-file fused scanner's indexed result.
    fileprivate init(fusedText: String, identity: SPSourceIdentity, bytes: [UInt8],
                     lineOffsets: [Int], lineScalars: [Int], blockScalars: [Int],
                     budget: inout SPBudget) throws {
        guard lineOffsets.count == lineScalars.count, !lineOffsets.isEmpty,
              lineOffsets[0] == 0, lineScalars[0] == 0 else { throw SPFailure.invalidOwnership }
        var indexedLines: [Line] = []
        indexedLines.reserveCapacity(lineOffsets.count)
        for index in lineOffsets.indices {
            try budget.step(.validation)
            indexedLines.append(Line(offset: lineOffsets[index], scalars: lineScalars[index]))
        }
        self.identity = identity
        text = fusedText
        self.bytes = bytes
        lines = indexedLines
        self.blockScalars = blockScalars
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

// An intentionally restricted S1 implementation slice. It indexes source
// while scanning marker-free text and fails closed at the first opener. No
// experimental unsupported input is represented as a successful tape.
struct SOFusedTextScan {
    let source: SPSourceBuffer
    let admissionBytes: Int
    let scannedBytes: Int
    let markerLookaheads: Int
    fileprivate init(source: SPSourceBuffer, admissionBytes: Int, scannedBytes: Int, markerLookaheads: Int) {
        self.source = source
        self.admissionBytes = admissionBytes
        self.scannedBytes = scannedBytes
        self.markerLookaheads = markerLookaheads
    }
}

enum SOFusedTextScanner {
    static func scan(_ text: String, name: String, limits: LiquidLimits, budget: inout SPBudget) throws -> SOFusedTextScan {
        try limits.validate()
        try Task.checkCancellation()
        // Match the existing admission/error precedence before charging work.
        // UTF8View.count is an extra source operation, not a byte materialization.
        let byteCount = text.utf8.count
        guard byteCount <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(byteCount)
        for byte in text.utf8 {
            try budget.step(.source)
            bytes.append(byte)
        }
        let identity = SPSourceIdentity(name)
        var offsets = [0], lineScalars = [0], blocks = [0]
        var scalars = 0, lookaheads = 0
        for index in bytes.indices {
            try budget.step(.framing)
            let byte = bytes[index]
            if byte == 123 && index + 1 < bytes.count {
                try budget.step(.markers)
                lookaheads += 1
                let next = bytes[index + 1]
                if next == 123 || next == 37 {
                    throw SPFailure.unsupported("fused scanner structural framing not implemented", index)
                }
            }
            if (byte & 0xC0) != 0x80 { scalars += 1 }
            if byte == 10 { offsets.append(index + 1); lineScalars.append(scalars) }
            if (index + 1).isMultiple(of: 256) { blocks.append(scalars) }
        }
        let source = try SPSourceBuffer(fusedText: text, identity: identity, bytes: bytes,
                                        lineOffsets: offsets, lineScalars: lineScalars, blockScalars: blocks,
                                        budget: &budget)
        try Task.checkCancellation()
        return SOFusedTextScan(source: source, admissionBytes: bytes.count, scannedBytes: bytes.count, markerLookaheads: lookaheads)
    }
}

// Bounded source admission precedes the source-derived work budget. The
// admitted string and exact count travel together, so later code cannot
// accidentally recount or pair a count with a different source.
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
    // Each byte and following marker test keeps the original charge order.
    mutating func advanceOrdinaryRun() throws {
        guard position < bytes.count else { throw SPFailure.invalidOwnership }
        while true {
            let byte = bytes[position]
            try budget.step(.framing)
            position += 1
            if (byte & 0xC0) != 0x80 { scalars += 1 }
            if byte == 10 { lineOffsets.append(position); lineScalars.append(scalars) }
            if position.isMultiple(of: 256) { blockScalars.append(scalars) }
            guard position < bytes.count else { return }
            try budget.step(.markers)
            if bytes[position] == 123 && position + 1 < bytes.count {
                let next = bytes[position + 1]
                if next == 123 || next == 37 { return }
            }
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

struct SPOwnedFrame: Sendable {
    let kind: String
    let span: SPSourceSpan
    let body: SPSourceSpan
    let parent: Int?
    let executable: Bool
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

struct SPResult {
    let template: LiquidTemplate
    let source: SPSourceBuffer
    let frames: [SPOwnedFrame]
    let work: [Int]
    let recoveries: [SPRecovery]
}

extension LiquidTemplate {
    fileprivate init(spAst: ASTNode, original: String, mode: LiquidSyntaxMode) {
        self.ast = spAst
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = .standard
    }
}

// Invocation-owned block construction. The frame keeps its opening source
// identity and the enclosing liquid statement, so a close cannot search
// outward or escape a multiline body.
private enum SPBlockDirective {
    case openIf, openUnless, elsif, otherwise, endIf, endUnless, ordinary

    init(_ name: String) {
        switch name {
        case "if": self = .openIf
        case "unless": self = .openUnless
        case "elsif": self = .elsif
        case "else": self = .otherwise
        case "endif": self = .endIf
        case "endunless": self = .endUnless
        default: self = .ordinary
        }
    }
}

private struct SPConditionalBlock {
    enum Kind { case conditional, unless }
    let kind: Kind
    let opening: SPOwnedFrame
    let liquidParent: Int?
    let condition: LiquidExpression
    var bodyStart: Int
    var lastEnd: Int
    var thenNodes: [ASTNode] = []
    var branches: [(LiquidExpression, [ASTNode])] = []
    var activeCondition: LiquidExpression?
    var activeNodes: [ASTNode] = []
    var elseNodes: [ASTNode]?
    var discarded = false

    mutating func finishBranch() {
        if let condition = activeCondition {
            branches.append((condition, activeNodes))
            activeCondition = nil
            activeNodes = []
        }
    }

    mutating func append(_ node: ASTNode) {
        if discarded { return }
        if elseNodes != nil { elseNodes!.append(node) }
        else if activeCondition != nil { activeNodes.append(node) }
        else { thenNodes.append(node) }
    }
}

// Assembly support has no scanner or parser entry point. The native
// assembly and historical comparison adapter share these exact bounded
// helpers and transfer the same invocation-owned budget.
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
                guard extensionProfile == .closedSystemV1 else { throw SPFailure.invalidOwnership }
                pending.append(value)
            case .literal, .variable:
                break
            default:
                throw SPFailure.unsupported("condition expression outside slice", 0)
            }
        }
    }

    mutating func validateRecoveryASTWork(_ ast: ASTNode) throws {
        var nodes = [ast]
        var expressions: [LiquidExpression] = []
        var visited = 0
        func checkpoint(_ count: Int) throws {
            if count.isMultiple(of: 32) {
                recoveryCheckpoint?("ast-validation", count)
                try Task.checkCancellation()
            }
        }
        while let node = nodes.popLast() {
            try checkpoint(visited)
            visited += 1
            try budget.step(.validation)
            for child in node.children { try budget.step(.validation); nodes.append(child) }
            for expression in node.expressions { try budget.step(.validation); expressions.append(expression) }
        }
        while let expression = expressions.popLast() {
            try checkpoint(visited)
            visited += 1
            try budget.step(.validation)
            func append(_ child: LiquidExpression) throws {
                try budget.step(.validation)
                expressions.append(child)
            }
            switch expression {
            case .binary(let left, _, let right), .unknownCondition(let left, _, let right),
                 .range(let left, let right), .access(let left, let right, _):
                try append(left); try append(right)
            case .unary(_, let value), .systemAccess(let value, _):
                try append(value)
            case .filtered(let value, let filters):
                try append(value)
                for filter in filters {
                    for argument in filter.arguments { try append(argument) }
                    for argument in filter.namedArguments { try append(argument.value) }
                }
            case .literal, .variable: break
            case .call, .test: throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
            }
        }
    }

    func location(_ offset: Int, suppressErrorText: Bool = false) -> RenderLocation {
        RenderLocation(line: source.line(at: offset), suppressErrorText: suppressErrorText, hasOriginalSource: true)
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
struct SPParser: SPAssemblyContext {
    let source: SPSourceBuffer
    let mode: LiquidSyntaxMode
    let extensionProfile: LiquidExtensionProfile
    let limits: LiquidLimits
    var budget: SPBudget
    let afterCompletion: (@Sendable () -> Void)?
    let conditionCheckpoint: (@Sendable (String, Int) -> Void)?
    let recoveryCheckpoint: (@Sendable (String, Int) -> Void)?
    let blockCheckpoint: (@Sendable (String, Int) -> Void)?
    var recoveries: [SPRecovery] = []
    var observedWork: [Int] { budget.work }

    init(_ source: String, mode: LiquidSyntaxMode, name: String = "root",
         limits: LiquidLimits = .default,
         workCeiling: Int? = nil, afterCompletion: (@Sendable () -> Void)? = nil,
         checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil,
         conditionCheckpoint: (@Sendable (String, Int) -> Void)? = nil,
         recoveryCheckpoint: (@Sendable (String, Int) -> Void)? = nil,
         blockCheckpoint: (@Sendable (String, Int) -> Void)? = nil) throws {
        try limits.validate()
        try Task.checkCancellation()
        let size = source.utf8.count
        guard size <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        var budget = SPBudget(bytes: size, ceiling: workCeiling, checkpoint: checkpoint)
        self.source = try SPSourceBuffer(source, name: name, budget: &budget)
        self.mode = mode
        // The retained experimental projector remains the standard oracle.
        self.extensionProfile = .standard
        self.limits = limits
        self.afterCompletion = afterCompletion
        self.conditionCheckpoint = conditionCheckpoint
        self.recoveryCheckpoint = recoveryCheckpoint
        self.blockCheckpoint = blockCheckpoint
        self.budget = budget
    }

    mutating func parse() throws -> SPResult {
        do { return try project() }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    // An isolated single-tag harness projects an owned condition into the
    // shared AST. Its T/F branches are test markers, not parsed template text.
    mutating func conditionHarness() throws -> SPResult {
        do {
            let document = try frame()
            guard let part = document.parts.first, part.kind == .tag else {
                throw SPFailure.invalidOwnership
            }
            let frame = document.frames[part.frame]
            guard frame.kind == "if", frame.executable, frame.parent == nil,
                  frame.span.start.offset == 0 else { throw SPFailure.invalidOwnership }
            let thenNodes: [ASTNode]
            let elseNodes: [ASTNode]?
            if document.parts.count == 1, frame.span.end.offset == source.bytes.count {
                thenNodes = [.text("T")]
                elseNodes = [.text("F")]
            } else {
                let parts = document.parts
                guard parts.count == 3 || parts.count == 5,
                      parts[1].kind == .text, parts.last?.kind == .tag,
                      let last = parts.last,
                      document.frames[last.frame].kind == "endif",
                      document.frames[last.frame].span.end.offset == source.bytes.count else {
                    throw SPFailure.unsupported("condition harness body outside slice", frame.span.end.offset)
                }
                try emptyTagBody(document.frames[last.frame])
                thenNodes = [.text(source.value(parts[1].visible ?? document.frames[parts[1].frame].body.range))]
                if parts.count == 5 {
                    guard parts[2].kind == .tag, document.frames[parts[2].frame].kind == "else",
                          parts[3].kind == .text else {
                        throw SPFailure.unsupported("condition harness branch outside slice", frame.span.end.offset)
                    }
                    try emptyTagBody(document.frames[parts[2].frame])
                    elseNodes = [.text(source.value(parts[3].visible ?? document.frames[parts[3].frame].body.range))]
                } else {
                    elseNodes = nil
                }
            }
            let parts = try tagParts(frame.body.range)
            let span = try child(parts.rest, of: frame.body)
            var reader = try SPExpressionReader(source: source, span: span, mode: mode,
                                                depthLimit: limits.nestingDepth, budget: budget)
            let expression: LiquidExpression
            do {
                expression = try reader.condition(checkpoint: conditionCheckpoint)
                budget = reader.budget
            } catch {
                budget = reader.budget
                throw error
            }
            try validateConditionWork(expression)
            let ast = ASTNode.template([.if(condition: expression, then: thenNodes,
                                            elsif: [], else: elseNodes,
                                            location: location(frame.span.start.offset))])
            try validateTemplate(ast, limits: limits)
            try budget.step(.completion)
            afterCompletion?()
            return SPResult(template: LiquidTemplate(spAst: ast, original: source.text, mode: mode),
                            source: source, frames: document.frames, work: budget.work, recoveries: [])
        } catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    private mutating func emptyTagBody(_ frame: SPOwnedFrame) throws {
        guard frame.executable, frame.parent == nil else { throw SPFailure.invalidOwnership }
        let parts = try tagParts(frame.body.range)
        var position = parts.rest.lowerBound
        try skipSpace(&position, end: parts.rest.upperBound, phase: .validation)
        guard position == parts.rest.upperBound else {
            throw SPFailure.unsupported("condition harness tag arguments", position)
        }
    }

    mutating func frame() throws -> SPFramedDocument {
        var framer = SPFramer(source: source, maxDepth: limits.nestingDepth, budget: budget)
        defer { budget = framer.budget }
        return try framer.frame()
    }

    private mutating func project() throws -> SPResult {
        recoveries.removeAll(keepingCapacity: true)
        let document = try frame()
        var nodes: [ASTNode] = []
        var statements: [ASTNode] = []
        var liquidParent: Int?
        var blocks: [SPConditionalBlock] = []
        var sawConditional = false
        func append(_ node: ASTNode) throws {
            if !blocks.isEmpty { try budget.step(.validation) }
            if let last = blocks.indices.last, blocks[last].liquidParent == liquidParent {
                blocks[last].append(node)
            } else if liquidParent != nil { statements.append(node) }
            else { nodes.append(node) }
        }
        for part in document.parts {
            try budget.step(.validation)
            let frame = document.frames[part.frame]
            if let parent = liquidParent, frame.parent != parent {
                if blocks.last?.liquidParent == parent {
                    throw SPFailure.syntax("Conditional tag was never closed", blocks.last!.opening.span.start.offset)
                }
                liquidParent = nil
                try append(.liquid(body: statements))
                statements.removeAll()
            }
            if let last = blocks.indices.last, blocks[last].liquidParent == liquidParent {
                guard frame.span.start.offset >= blocks[last].bodyStart,
                      frame.span.start.offset >= blocks[last].lastEnd else { throw SPFailure.invalidOwnership }
                blocks[last].lastEnd = frame.span.end.offset
            }
            let body = frame.body.range
            let opening = frame.span.start.offset
            switch part.kind {
            case .text:
                try append(.text(source.value(part.visible ?? body)))
            case .raw:
                try append(.raw(source.value(part.visible ?? body)))
            case .opaque:
                if liquidParent == nil { try append(.comment) }
            case .output:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                try append(.output(try expression(frame.body, allowEmpty: true), location: location(opening)))
            case .tag, .statement:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                let parts = try tagParts(body)
                switch SPBlockDirective(parts.name) {
                case .openIf, .openUnless:
                    guard blocks.count + 1 < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    try budget.step(.validation)
                    blockCheckpoint?("open", opening)
                    try Task.checkCancellation()
                    blockCheckpoint?("header", opening)
                    try Task.checkCancellation()
                    let value = try condition(child(parts.rest, of: frame.body))
                    blocks.append(SPConditionalBlock(kind: parts.name == "if" ? .conditional : .unless,
                                                     opening: frame, liquidParent: liquidParent, condition: value,
                                                     bodyStart: frame.span.end.offset, lastEnd: frame.span.end.offset))
                    sawConditional = true
                case .elsif, .otherwise:
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        throw SPFailure.syntax("Unexpected branch directive", opening)
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("branch", opening)
                    try Task.checkCancellation()
                    blocks[last].bodyStart = frame.span.end.offset
                    if parts.name == "else" {
                        if blocks[last].elseNodes != nil || blocks[last].discarded { blocks[last].discarded = true }
                        else { blocks[last].finishBranch(); blocks[last].elseNodes = [] }
                    } else if blocks[last].elseNodes != nil || blocks[last].discarded {
                        // Parse the owned header for errors but never append its
                        // condition or body to the executable branch tree.
                        _ = try condition(child(parts.rest, of: frame.body))
                        blocks[last].discarded = true
                    } else {
                        blocks[last].finishBranch()
                        blocks[last].activeCondition = try condition(child(parts.rest, of: frame.body))
                    }
                case .endIf, .endUnless:
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        throw SPFailure.syntax("Unexpected closing directive", opening)
                    }
                    let expected = blocks[last].kind == .conditional ? "endif" : "endunless"
                    guard parts.name == expected else { throw SPFailure.syntax("Mismatched closing directive", opening) }
                    // The matching close has already been established in the
                    // current owned frame. Its remaining bytes are inert data,
                    // not an expression or a source of further directives.
                    try inertClosingSuffix(frame)
                    try budget.step(.validation)
                    blockCheckpoint?("close", opening)
                    try Task.checkCancellation()
                    blocks[last].finishBranch()
                    let block = blocks.removeLast()
                    if let enclosing = blocks.indices.last, blocks[enclosing].liquidParent == liquidParent {
                        blocks[enclosing].lastEnd = frame.span.end.offset
                    }
                    let node: ASTNode
                    if block.kind == .unless && block.branches.isEmpty {
                        node = .unless(condition: block.condition, then: block.thenNodes, else: block.elseNodes,
                                       location: location(block.opening.span.start.offset, suppressErrorText: mode != .strict2))
                    } else {
                        let initial: LiquidExpression = block.kind == .unless ? .unary(op: .not, expr: block.condition) : block.condition
                        node = .if(condition: initial, then: block.thenNodes, elsif: block.branches, else: block.elseNodes,
                                   location: location(block.opening.span.start.offset, suppressErrorText: mode != .strict2))
                    }
                    try append(node)
                case .ordinary:
                    try append(statement(parts, in: frame.body, at: opening))
                }
            case .liquid:
                guard frame.executable else { throw SPFailure.invalidOwnership }
                liquidParent = part.frame
            }
        }
        if let parent = liquidParent {
            if blocks.last?.liquidParent == parent {
                throw SPFailure.syntax("Conditional tag was never closed", blocks.last!.opening.span.start.offset)
            }
            liquidParent = nil
            try append(.liquid(body: statements))
        }
        if let block = blocks.last {
            throw SPFailure.syntax("Conditional tag was never closed", block.opening.span.start.offset)
        }
        let ast = ASTNode.template(nodes)
        if sawConditional || !recoveries.isEmpty { try validateRecoveryASTWork(ast) }
        if sawConditional { blockCheckpoint?("final-validation", source.bytes.count); try Task.checkCancellation() }
        try validateTemplate(ast, limits: limits)
        try budget.step(.completion)
        afterCompletion?()
        return SPResult(template: LiquidTemplate(spAst: ast, original: source.text, mode: mode),
                        source: source, frames: document.frames, work: budget.work, recoveries: recoveries)
    }

    // Recovery may precede independently owned later frames. Validate the
    // resulting tree iteratively, charging every visit and child edge before
    // the shared validator. No tree escapes on cancellation or exhaustion.
    private mutating func statement(_ parts: TagParts, in owner: SPSourceSpan, at position: Int) throws -> ASTNode {
        switch parts.name {
        case "assign":
            var cursor = parts.rest.lowerBound
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            let name = try identifier(&cursor, end: parts.rest.upperBound)
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            guard cursor < parts.rest.upperBound, source.bytes[cursor] == 61 else {
                throw SPFailure.syntax("Expected assignment '='", cursor)
            }
            try budget.step(.expression) // Assignment separator.
            return .assign(variable: name, value: try expression(child((cursor + 1)..<parts.rest.upperBound, of: owner)),
                           location: location(position, suppressErrorText: mode != .strict2))
        case "echo":
            return .echo(expression: try expression(child(parts.rest, of: owner)), location: location(position))
        default:
            throw SPFailure.unsupported("liquid statement \(parts.name)", position)
        }
    }

    private func child(_ range: Range<Int>, of owner: SPSourceSpan) throws -> SPSourceSpan {
        guard let span = source.span(range.lowerBound, range.upperBound), owner.contains(span) else {
            throw SPFailure.invalidOwnership
        }
        return span
    }

    private mutating func expression(_ span: SPSourceSpan, allowEmpty: Bool = false) throws -> LiquidExpression {
        var expression = try SPExpressionReader(source: source, span: span, mode: mode,
                                                depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = expression.budget }
        switch try expression.expression(allowEmpty: allowEmpty, checkpoint: recoveryCheckpoint) {
        case .success(let value): return value
        case .recovered(let value, let witnesses):
            for witness in witnesses {
                guard span.contains(witness.span) else { throw SPFailure.invalidOwnership }
            }
            recoveries.append(contentsOf: witnesses)
            return value
        case .rejected(let failure): throw failure
        }
    }

    private mutating func condition(_ span: SPSourceSpan) throws -> LiquidExpression {
        var reader = try SPExpressionReader(source: source, span: span, mode: mode,
                                            depthLimit: limits.nestingDepth, budget: budget)
        let value: LiquidExpression
        do { value = try reader.condition(checkpoint: conditionCheckpoint); budget = reader.budget }
        catch { budget = reader.budget; throw error }
        try validateConditionWork(value)
        return value
    }

    private mutating func inertClosingSuffix(_ frame: SPOwnedFrame) throws {
        guard frame.executable else { throw SPFailure.invalidOwnership }
        // Retain the former validation and accounting for ordinary closes.
        let parts = try tagParts(frame.body.range)
        _ = try child(parts.rest, of: frame.body)
        var position = parts.rest.lowerBound
        try skipSpace(&position, end: parts.rest.upperBound, phase: .validation)
        while position < parts.rest.upperBound {
            let amount = min(256, parts.rest.upperBound - position)
            try budget.step(.validation, by: amount)
            position += amount
        }
    }



}

func identifierStart(_ byte: UInt8) -> Bool {
    SOFilterNameGrammar.identifierStart(byte)
}

func isASCIISpace(_ byte: UInt8) -> Bool {
    byte == 32 || byte == 9 || byte == 10 || byte == 13
}

