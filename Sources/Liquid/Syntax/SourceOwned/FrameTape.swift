// SPDX-License-Identifier: Apache-2.0
// Sealed original-source frame ownership.

enum SOFrameRole: UInt8 {
    case text, output, tag, raw, opaque, liquid, statement, protected
    case quoted, nestedComment, nestedRaw, nestedDoc, inertTag, inlineComment
}

enum SOProtection: UInt8 {
    case none, quoted, comment, raw, doc, inertTag, inlineComment
}

struct SOFrameEvent {
    fileprivate(set) var role: SOFrameRole
    fileprivate(set) var complete: Range<Int>
    fileprivate(set) var body: Range<Int>
    let parent: Int?
    let protection: SOProtection
    let leftTrim: Bool
    let rightTrim: Bool
    var payload: Range<Int>? {
        guard protection == .none else { return nil }
        switch role {
        case .output, .tag, .statement, .liquid: return body
        default: return nil
        }
    }
    fileprivate init(complete: Range<Int>, body: Range<Int>, parent: Int?, protection: SOProtection, leftTrim: Bool, rightTrim: Bool) {
        self.role = .protected
        self.complete = complete
        self.body = body
        self.parent = parent
        self.protection = protection
        self.leftTrim = leftTrim
        self.rightTrim = rightTrim
    }
}

// An incomplete frame may prove a diagnostic extent, never an executable
// owner. Only the native framer may mint this rejection-only witness.
struct SORejectedOutputQuote: Error {
    private let bytes: [UInt8]
    private let frame: DiagnosticSourceFrame
    private let offset: Int
    private let identity: DiagnosticSourceIdentity

    fileprivate init(bytes: [UInt8], frame: DiagnosticSourceFrame, offset: Int,
                     identity: DiagnosticSourceIdentity) {
        self.bytes = bytes
        self.frame = frame
        self.offset = offset
        self.identity = identity
    }

    // Preserve the existing rejection-only control adapter. Both callers use
    // the same typed diagnostic authority and the same invocation-owned budget.
    func publicDiagnostic(mode: LiquidSyntaxMode, budget: inout SPBudget) throws -> Error {
        try retainedDiagnostic(mode: mode, budget: &budget).projected()
    }

    func retainedDiagnostic(mode: LiquidSyntaxMode, budget: inout SPBudget) throws -> SONativeDiagnostic {
        try Task.checkCancellation()
        if mode != .strict2 {
            try budget.step(.validation)
            return SONativeDiagnostic(sourceIdentity: identity,
                                      reason: .lexical(.unterminatedString(position: offset)))
        }
        // Charge the existing byte owner's LF/scalar prefix scan and
        // context materialization exactly on the terminal rejection path.
        for count in [frame.anchor, frame.markup.count, 1] {
            var remaining = count
            while remaining > 0 {
                let step = min(remaining, 256)
                try budget.step(.validation, by: step)
                remaining -= step
            }
        }
        let character = Character(UnicodeScalar(bytes[offset]))
        let origin = try DiagnosticSourceSnapshot(admittedUTF8: bytes, identity: identity)
            .unexpectedCharacter(character, at: offset, frame: frame)
        if case .resolved = origin {
            return SONativeDiagnostic(sourceIdentity: identity,
                                      reason: .lexical(.unexpectedCharacter(character, position: offset, origin: origin)))
        }
        return SONativeDiagnostic(sourceIdentity: identity,
                                  reason: .lexical(.unterminatedString(position: offset)))
    }
}

// Genuine doc ownership has already failed. This value cannot issue a
// tape, child or executable payload. Retain the actual opening token and
// source identity; select the existing public error only at policy entry.
struct SORejectedDocBlock: Error {
    private let opening: Token
    private let bodyStart: Int
    private let nested: Bool
    private let identity: DiagnosticSourceIdentity
    private let invalidMarkupToken: Token?
    private let kind: String
    private let invalidMarkup: Bool

    fileprivate init(opening: Token, bodyStart: Int, nested: Bool,
                     identity: DiagnosticSourceIdentity, invalidMarkupToken: Token? = nil,
                     kind: String = "doc", invalidMarkup: Bool = false) {
        self.opening = opening
        self.bodyStart = bodyStart
        self.nested = nested
        self.identity = identity
        self.invalidMarkupToken = invalidMarkupToken
        self.kind = kind
        self.invalidMarkup = invalidMarkup
    }

    func retainedDiagnostic(mode: LiquidSyntaxMode, budget: inout SPBudget) throws -> SONativeDiagnostic {
        try Task.checkCancellation()
        try budget.step(.validation)
        if let token = invalidMarkupToken {
            let error: ParserError = mode == .strict2
                ? .invalidBlockMarkup(kind, opening: opening)
                : .unexpectedToken(token)
            return SONativeDiagnostic(sourceIdentity: identity, reason: .parser(error))
        }
        if invalidMarkup {
            return SONativeDiagnostic(sourceIdentity: identity,
                reason: .parser(.invalidBlockMarkup(kind, opening: opening)))
        }
        if kind == "raw" {
            // Preserve the retained parser's explicit EOF sentinel in
            // lax/strict; strict2 retains the actual raw opening token.
            let error: ParserError = mode == .strict2
                ? .unclosedShopifyBlock("raw", opening: opening)
                : .unexpectedToken(Token(type: .text(InlineString()), position: 0, line: 0, column: 0))
            return SONativeDiagnostic(sourceIdentity: identity, reason: .parser(error))
        }
        let error: LexerError
        if mode == .strict2 {
            error = nested ? .invalidDocNesting(opening: opening)
                           : .unclosedShopifyBlock("doc", opening: opening)
        } else {
            error = .unclosedDelimiter(nested ? "nested doc" : "doc", position: bodyStart)
        }
        try Task.checkCancellation()
        return SONativeDiagnostic(sourceIdentity: identity, reason: .lexical(error))
    }
}

// A proven first numeric line in a simple liquid owner cannot mint a
// statement frame. Preserve its real source offset independently of the
// legacy nested-template public presentation (line 1, column 4).
struct SORejectedLiquidLine: Error {
    private let value: Double
    private let offset: Int
    private let identity: DiagnosticSourceIdentity

    fileprivate init(value: Double, offset: Int, identity: DiagnosticSourceIdentity) {
        self.value = value
        self.offset = offset
        self.identity = identity
    }

    func retainedDiagnostic(budget: inout SPBudget) throws -> SONativeDiagnostic {
        try Task.checkCancellation()
        try budget.step(.validation)
        return SONativeDiagnostic(sourceIdentity: identity,
                                  reason: .liquidLineUnexpectedNumber(value: value, originalOffset: offset, legacyLine: 1))
    }
}

// Complete-output authority is minted only by the sealed tape. Keep the
// historical comparator's policy distinct from native output grammar.
fileprivate enum SOOutputAuthority: Equatable {
    case none, native
}

// A candidate may prove the position of a later owner without authorizing
// its payload. The complete reader alone issues this tape-bound grant after
// the existing exact, ordered recovery-witness validation succeeds.
struct SOConditionalTailGrant {
    fileprivate let tape: SOTapeIdentity
    fileprivate let frame: Int
    fileprivate init(tape: SOTapeIdentity, frame: Int) {
        self.tape = tape
        self.frame = frame
    }
}

fileprivate struct SOConditionalQuoteBoundary {
    let frame: Int
    let offset: Int
    let close: Int
    let laterFrameStarts: [Int]
    // Rejection-only: the retained strict2 lexer can pair the first
    // extra quote with the next output's opening quote, then encounter
    // its genuine unmatched closing quote outside the first raw frame.
    let strict2UnmappedQuote: Int?
    // Distinct conditional family: only the existing leading-dash recovery
    // may discharge this incomplete quote. Never grants a later owner.
    let leadingDash: Int?
    // Paired fragment ending in a discarded closing quote. This proof
    // is confined to a single original terminal output owner.
    let pairedJunkEnd: Int?

    init(frame: Int, offset: Int, close: Int, laterFrameStarts: [Int],
         strict2UnmappedQuote: Int?, leadingDash: Int? = nil, pairedJunkEnd: Int? = nil) {
        self.frame = frame
        self.offset = offset
        self.close = close
        self.laterFrameStarts = laterFrameStarts
        self.strict2UnmappedQuote = strict2UnmappedQuote
        self.leadingDash = leadingDash
        self.pairedJunkEnd = pairedJunkEnd
    }
}

// Only a sealed tape can mint this wrapper. Checked source spans alone
// cannot be passed to SOExpressionReader as executable payloads.
struct SOOwnedPayload {
    fileprivate let span: SPSourceSpan
    // Only the original complete output payload may carry this permission.
    // A checked child span cannot invent an original delimiter.
    fileprivate let plainOutputEnd: Bool
    // A provisional terminal quote boundary is not unconditional grammar
    // authority. Only the complete output reader may discharge this witness.
    fileprivate let terminalStrayQuote: Int?
    // Child and header-operand owners deliberately do not inherit
    // complete-output authority, even for an equal-sized child span.
    fileprivate let outputAuthority: SOOutputAuthority
    // Native policy provenance survives checked children, but does not
    // confer complete-output authority, a new frame, or a delimiter.
    fileprivate let nativeGrammar: Bool
    fileprivate let conditionalTape: SOTapeIdentity?
    fileprivate let conditionalBoundary: SOConditionalQuoteBoundary?
    fileprivate init(_ span: SPSourceSpan, plainOutputEnd: Bool = false,
                     terminalStrayQuote: Int? = nil, outputAuthority: SOOutputAuthority = .none,
                     nativeGrammar: Bool = false, conditionalTape: SOTapeIdentity? = nil,
                     conditionalBoundary: SOConditionalQuoteBoundary? = nil) {
        self.span = span
        self.plainOutputEnd = plainOutputEnd
        self.terminalStrayQuote = terminalStrayQuote
        self.outputAuthority = outputAuthority
        self.nativeGrammar = nativeGrammar
        self.conditionalTape = conditionalTape
        self.conditionalBoundary = conditionalBoundary
    }
    var range: Range<Int> { span.range }

    func child(_ range: Range<Int>, source: SPSourceBuffer) throws -> SOOwnedPayload {
        guard terminalStrayQuote == nil, source.identity === span.start.identity,
              let child = source.span(range.lowerBound, range.upperBound), span.contains(child) else {
            throw SPFailure.invalidOwnership
        }
        return SOOwnedPayload(child, nativeGrammar: nativeGrammar)
    }
}

// The SOEP grammar entry requires the typed authority, even though its
// implementation reuses the established source-owned expression grammar.
struct SOExpressionReader {
    private var reader: SPExpressionReader
    private let owner: SOOwnedPayload
    private let completeOutput: Bool
    private let mode: LiquidSyntaxMode
    private(set) var conditionalGrant: SOConditionalTailGrant?
    init(source: SPSourceBuffer, payload: SOOwnedPayload, mode: LiquidSyntaxMode,
         extensionProfile: LiquidExtensionProfile = .standard,
         depthLimit: Int, budget: SPBudget, completeOutput: Bool = false,
         ownedLexicalDiagnostics: Bool = false) throws {
        guard source.identity === payload.span.start.identity,
              !completeOutput || payload.outputAuthority != .none,
              payload.outputAuthority != .native || completeOutput,
              payload.terminalStrayQuote == nil || completeOutput else { throw SPFailure.invalidOwnership }
        owner = payload
        self.completeOutput = completeOutput
        self.mode = mode
        reader = try SPExpressionReader(source: source, span: payload.span, mode: mode,
                                        extensionProfile: extensionProfile,
                                        depthLimit: depthLimit, budget: budget,
                                        plainOutputEnd: completeOutput && payload.plainOutputEnd,
                                        terminalStrayQuote: payload.terminalStrayQuote,
                                        ownedLexicalDiagnostics: ownedLexicalDiagnostics,
                                        ownedOutputDiagnostics: completeOutput && ownedLexicalDiagnostics,
                                        nativeOutputGrammar: completeOutput && payload.outputAuthority == .native,
                                        nativeOwnedGrammar: payload.nativeGrammar,
                                        conditionalLeadingDash: payload.conditionalBoundary?.leadingDash,
                                        conditionalPairedJunkEnd: payload.conditionalBoundary?.pairedJunkEnd)
    }
    var budget: SPBudget { reader.budget }
    var headerOffset: Int { reader.headerOffset }

    // Reject before any cursor movement or charge. A reader selected for
    // the complete output grammar cannot change entry family mid-stream.
    private func requireHeaderAuthority() throws {
        guard !completeOutput, owner.terminalStrayQuote == nil else {
            throw SPFailure.invalidOwnership
        }
    }

    mutating func headerPeek() throws -> UInt8? {
        try requireHeaderAuthority()
        return try reader.headerPeek()
    }
    mutating func headerConsume(_ delimiter: UInt8) throws -> Bool {
        try requireHeaderAuthority()
        return try reader.headerConsume(delimiter)
    }
    mutating func headerConsumeWord(_ word: StaticString) throws -> Bool {
        try requireHeaderAuthority()
        return try reader.headerConsumeWord(word)
    }
    mutating func headerAttributeName() throws -> InlineString? {
        try requireHeaderAuthority()
        return try reader.headerAttributeName()
    }
    mutating func headerUnexpected() throws -> Never {
        try requireHeaderAuthority()
        try reader.headerUnexpected()
    }
    mutating func headerDiscardLexeme() throws {
        try requireHeaderAuthority()
        try reader.headerDiscardLexeme()
    }
    mutating func headerDiscardRemainder() throws {
        try requireHeaderAuthority()
        try reader.headerDiscardRemainder()
    }
    mutating func headerExpression(allowStrict2Filters: Bool = false) throws -> LiquidExpression {
        try requireHeaderAuthority()
        let result = try reader.headerExpression(allowStrict2Filters: allowStrict2Filters)
        guard owner.span.contains(result.consumed) else { throw SPFailure.invalidOwnership }
        return result.expression
    }
    mutating func headerPartialReference() throws -> LiquidExpression {
        try requireHeaderAuthority()
        let result = try reader.headerPartialReference()
        guard owner.span.contains(result.consumed) else { throw SPFailure.invalidOwnership }
        return result.expression
    }
    mutating func headerCaseOperand() throws -> LiquidExpression {
        try requireHeaderAuthority()
        return try reader.headerCaseOperand()
    }
    mutating func headerIdentifier(allowEmpty: Bool = false) throws -> InlineString {
        try requireHeaderAuthority()
        return try reader.headerIdentifier(allowEmpty: allowEmpty)
    }
    mutating func headerCaptureTarget() throws -> InlineString {
        try requireHeaderAuthority()
        return try reader.headerCaptureTarget()
    }
    mutating func headerOperand(cycleDotLookup: Bool = false) throws -> (expression: LiquidExpression, consumed: SOOwnedPayload) {
        try requireHeaderAuthority()
        let result = try reader.headerOperand(cycleDotLookup: cycleDotLookup)
        guard owner.span.contains(result.consumed) else { throw SPFailure.invalidOwnership }
        return (result.expression, SOOwnedPayload(result.consumed, nativeGrammar: owner.nativeGrammar))
    }
    mutating func requireHeaderEnd() throws {
        try requireHeaderAuthority()
        try reader.requireHeaderEnd()
    }
    mutating func discardCycleFragmentSuffix() throws {
        try requireHeaderAuthority()
        try reader.discardCycleFragmentSuffix()
    }
    mutating func expression(allowEmpty: Bool = false, assignmentRHS: Bool = false,
                             checkpoint: (@Sendable (String, Int) -> Void)? = nil) throws -> SPExpressionOutcome {
        // No grant survives a rejected or subsequent illegal entry.
        conditionalGrant = nil
        guard allowEmpty == completeOutput, !(completeOutput && assignmentRHS) else {
            return .rejected(.invalidOwnership)
        }
        let outcome: SPExpressionOutcome
        do {
            outcome = try reader.expression(allowEmpty: allowEmpty, assignmentRHS: assignmentRHS, checkpoint: checkpoint)
        } catch let error as LexerError {
            if mode == .strict2, let boundary = owner.conditionalBoundary,
               let later = boundary.strict2UnmappedQuote,
               case .unexpectedCharacter(_, let offset, _) = error,
               offset == boundary.offset {
                // Both quote locations were proved by framing. No later
                // expression reader or payload participates in rejection.
                try Task.checkCancellation()
                throw LexerError.unterminatedString(position: later)
            }
            throw error
        }
        if let boundary = owner.conditionalBoundary, let tape = owner.conditionalTape {
            if case .recovered = outcome {
                guard mode == .lax, completeOutput else { throw SPFailure.invalidOwnership }
                // SPExpressionReader.expression already validated the exact
                // one-byte quote witness and every ordered recovery span.
                try Task.checkCancellation()
                if boundary.leadingDash == nil && boundary.pairedJunkEnd == nil {
                    conditionalGrant = SOConditionalTailGrant(tape: tape, frame: boundary.frame)
                }
            }
        }
        return outcome
    }
    mutating func condition(checkpoint: (@Sendable (String, Int) -> Void)? = nil) throws -> LiquidExpression {
        try requireHeaderAuthority()
        return try reader.condition(checkpoint: checkpoint)
    }
}

fileprivate final class SOTapeIdentity: Sendable {}

// Each projected line still names a real, ordered scalar span inside its
// protected raw owner. The wrappers are literal render data, not source.
fileprivate enum SOLiquidRawFragment {
    case output(Range<Int>)
    case tag(Range<Int>)
    case blank(Range<Int>)
}

fileprivate struct SOLiquidNumericBoundary {
    let token: Range<Int>
    let value: Double
    let legacyLine: Int
}

struct SOFramePart {
    let role: SOFrameRole
    let frame: Int
    fileprivate var visible: Range<Int>?
    fileprivate let liquidRawFragments: [SOLiquidRawFragment]?
    // A nonexecutable, ordered rejection point in a liquid body. Unlike
    // early isolated framing rejection it must reach assembly in order.
    fileprivate let liquidNumericBoundary: SOLiquidNumericBoundary?
    fileprivate let sourceIdentity: SPSourceIdentity
    fileprivate let tapeIdentity: SOTapeIdentity
    fileprivate init(role: SOFrameRole, frame: Int, visible: Range<Int>?,
                     sourceIdentity: SPSourceIdentity, tapeIdentity: SOTapeIdentity,
                     liquidRawFragments: [SOLiquidRawFragment]? = nil,
                     liquidNumericBoundary: SOLiquidNumericBoundary? = nil) {
        self.role = role
        self.frame = frame
        self.visible = visible
        self.liquidRawFragments = liquidRawFragments
        self.liquidNumericBoundary = liquidNumericBoundary
        self.sourceIdentity = sourceIdentity
        self.tapeIdentity = tapeIdentity
    }
}

struct SOFrameTape {
    private let source: SPSourceBuffer
    private let identity: SOTapeIdentity
    private let events: [SOFrameEvent]
    private let parts: [SOFramePart]
    // At most one provisional unmatched quote boundary. A bounded later
    // frame may be structurally indexed, but cannot mint a payload before
    // the complete output reader discharges the original one-byte witness.
    private let terminalQuoteCandidate: SOConditionalQuoteBoundary?
    private init(source: SPSourceBuffer, identity: SOTapeIdentity, events: [SOFrameEvent], parts: [SOFramePart],
                 terminalQuoteCandidate: SOConditionalQuoteBoundary? = nil) {
        self.source = source
        self.identity = identity
        self.events = events
        self.parts = parts
        self.terminalQuoteCandidate = terminalQuoteCandidate
    }

    var sourceBuffer: SPSourceBuffer { source }

    // The source-owned structural scan is the sole tape-minting authority.
    static func nativeFraming(admission: SONativeSourceAdmission, name: String,
                              diagnosticIdentity: DiagnosticSourceIdentity = .anonymous, limits: LiquidLimits,
                              interpolatingTags: Set<String> = [],
                              budget: inout SPBudget) throws -> SOFrameTape {
        var cursor = try SONativeCursor(admission, name: name, diagnosticIdentity: diagnosticIdentity,
                                        limits: limits, budget: &budget)
        defer { budget = cursor.budget }
        let identity = SOTapeIdentity()
        var events: [SOFrameEvent] = []
        var parts: [SOFramePart] = []
        // Small templates hold a handful of frames: one allocation each
        // instead of repeated growth (larger tapes still grow geometrically).
        events.reserveCapacity(16)
        parts.reserveCapacity(16)
        var trimNext = false
        var terminalQuoteCandidate: SOConditionalQuoteBoundary?

        // The admitted byte array is immutable for the invocation. Capturing
        // it avoids copying the mutable cursor (and its indexed state) for
        // every delimiter lookahead; no source bytes are materialized here.
        let admittedBytes = cursor.bytes
        @inline(__always) func pair(_ offset: Int, _ a: UInt8, _ b: UInt8) -> Bool {
            guard offset >= 0, offset < admittedBytes.count, admittedBytes.count - offset >= 2 else { return false }
            return admittedBytes[offset] == a && admittedBytes[offset + 1] == b
        }
        // Only a genuinely recognized doc opener can reach these terminal
        // structural failures. Coordinates refer to that original owner,
        // never the final identifier of another tag or the nested opener.
        func rejectDocBlock(openingStart: Int, bodyStart: Int, leftTrim: Bool,
                            nested: Bool) throws -> Never {
            try Task.checkCancellation()
            try cursor.budget.step(.validation)
            let location = try cursor.coordinates(at: openingStart)
            let token = Token(type: .tagStart, position: openingStart,
                              line: location.line, column: location.column, trimLeft: leftTrim)
            throw SORejectedDocBlock(opening: token, bodyStart: bodyStart, nested: nested,
                                     identity: diagnosticIdentity)
        }

        // The original literal-tail proof remains unchanged. The separate
        // conditional continuation proof below can structurally index one
        // bounded later owner but cannot issue an executable payload.
        // Lookahead is charged and never moves or resets the native cursor.
        func plainTail(after close: Int, delimiter: UInt8) throws -> Bool {
            var scan = close + 2
            while scan < admittedBytes.count {
                try cursor.budget.step(.framing)
                if admittedBytes[scan] == delimiter || pair(scan, 123, 123) || pair(scan, 123, 37) {
                    return false
                }
                scan += 1
            }
            return true
        }
        // Conditional continuation proof, not another scanner authority:
        // the existing tape must subsequently frame the same extent. Admit
        // the old literal tail or a sequence of lexically simple
        // output/assignment frames separated by whitespace. Lookahead
        // grants no executable node; actual framing must agree in order.
        func conditionalTail(after close: Int, delimiter: UInt8) throws -> (starts: [Int], unmatched: Int?)? {
            if try plainTail(after: close, delimiter: delimiter) { return ([], nil) }
            var scan = close + 2
            func byte() throws -> UInt8? {
                try cursor.budget.step(.framing)
                return scan < admittedBytes.count ? admittedBytes[scan] : nil
            }
            func space() throws {
                while let b = try byte(), isASCIISpace(b) { scan += 1 }
            }
            func word() throws -> Bool {
                guard let first = try byte(),
                      (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return false }
                let lower = scan
                scan += 1
                while let b = try byte(), (65...90).contains(b) || (97...122).contains(b) ||
                        (48...57).contains(b) || b == 95 { scan += 1 }
                let spelling = String(decoding: admittedBytes[lower..<scan], as: UTF8.self)
                return SOFilterNameGrammar.headerKeyword(spelling) == nil
            }
            func lookup() throws -> Bool {
                guard try word() else { return false }
                while try byte() == 46 {
                    scan += 1
                    guard try word() else { return false }
                }
                return true
            }
            try space()
            var starts: [Int] = []
            var unmatched: Int?
            while scan < admittedBytes.count {
                // A same-delimiter literal was proved for the original
                // one-later-owner family only. Multi-owner continuation
                // stays on the unambiguous original lookup/assign grammar.
                if unmatched != nil { return nil }
                let start = scan
                let output = pair(scan, 123, 123)
                guard output || pair(scan, 123, 37) else { return nil }
                scan += 2
                try space()
                if output, let quote = try byte(), quote == 34 || quote == 39 {
                    scan += 1
                    // A same-delimiter continuation is admitted only for a
                    // single ordinary ASCII identifier-shaped literal. In
                    // strict2 its closing quote is the actual unmatched token.
                    let content = scan
                    guard let first = try byte(), (65...90).contains(first) ||
                          (97...122).contains(first) || first == 95 else { return nil }
                    while let b = try byte(), (65...90).contains(b) || (97...122).contains(b) ||
                            (48...57).contains(b) || b == 95 { scan += 1 }
                    guard scan > content, try byte() == quote else { return nil }
                    if quote == delimiter {
                        guard starts.isEmpty else { return nil }
                        unmatched = scan
                    }
                    scan += 1
                } else if output {
                    guard try lookup() else { return nil }
                } else {
                    let nameStart = scan
                    // assign is a reserved opening token, not a lookup.
                    for expected in [UInt8(97), 115, 115, 105, 103, 110] {
                        guard try byte() == expected else { return nil }
                        scan += 1
                    }
                    guard scan == nameStart + 6, let separator = try byte(),
                          isASCIISpace(separator) else { return nil }
                    try space()
                    guard try word() else { return nil }
                    try space()
                    guard try byte() == 61 else { return nil }
                    scan += 1
                    try space()
                    guard try lookup() else { return nil }
                }
                try space()
                guard pair(scan, output ? 125 : 37, 125) else { return nil }
                scan += 2
                try space()
                starts.append(start)
            }
            guard !starts.isEmpty else { return nil }
            return (starts, unmatched)
        }
        func nonterminalDashBoundary(bodyStart: Int, quote: Int, close: Int, delimiter: UInt8) throws -> Int? {
            var p = bodyStart
            while p < quote && isASCIISpace(admittedBytes[p]) {
                try cursor.budget.step(.framing); p += 1
            }
            guard quote - p >= 2, admittedBytes[p] == 45, isASCIISpace(admittedBytes[p + 1]) else { return nil }
            let dash = p
            p += 1
            while p < quote && isASCIISpace(admittedBytes[p]) {
                try cursor.budget.step(.framing); p += 1
            }
            guard p == quote else { return nil }
            p += 1
            let word = p
            while p < close {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[p]
                if !(65...90).contains(byte) && !(97...122).contains(byte) &&
                    byte != 95 && (p == word || (!(48...57).contains(byte) && byte != 46)) { break }
                p += 1
            }
            guard p > word else { return nil }
            while p < close && isASCIISpace(admittedBytes[p]) {
                try cursor.budget.step(.framing); p += 1
            }
            guard p == close else { return nil }
            // Check the forward boundary first. A normal paired quote
            // fails this test locally; never walk all prior owners for
            // every such frame. Only the single admitted conditional
            // boundary may reach the prior-owner census.
            guard try plainTail(after: close, delimiter: delimiter) else { return nil }
            for part in parts {
                try cursor.budget.step(.framing)
                guard part.role == .text || part.role == .output else { return nil }
            }
            return dash
        }
        // A pipe after an extra quote may identify a conditional close
        // only before a matching delimiter or brace transition. The tape
        // must agree with the exact close and its physical trim marker.
        func unmatchedFilterClose(from pipe: Int, delimiter: UInt8) throws -> (close: Int, starts: [Int], unmatched: Int?)? {
            var scan = pipe
            while scan < admittedBytes.count {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[scan]
                if pair(scan, 125, 125) {
                    guard scan > pipe,
                          let tail = try conditionalTail(after: scan, delimiter: delimiter) else { return nil }
                    return (scan, tail.starts, tail.unmatched)
                }
                if byte == delimiter || byte == 123 || byte == 125 { return nil }
                scan += 1
            }
            return nil
        }
        // The pinned lax filter scanner pairs an extra quote across a
        // pipe, then discards its trailing word and closing quote. Prove
        // only a complete terminal output, with a plain filter-name suffix.
        // No braces, later owner, child expression or synthesized token.
        func pairedFilterTail(from pipe: Int, delimiter: UInt8) throws -> (end: Int, close: Int)? {
            var scan = pipe + 1
            while scan < admittedBytes.count {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[scan]
                if byte == delimiter { break }
                if byte == 123 || byte == 125 { return nil }
                scan += 1
            }
            guard scan < admittedBytes.count else { return nil }
            scan += 1
            let word = scan
            while scan < admittedBytes.count {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[scan]
                if (65...90).contains(byte) || (97...122).contains(byte) ||
                    (48...57).contains(byte) || byte == 95 || byte == 45 {
                    scan += 1
                } else { break }
            }
            guard scan > word, scan < admittedBytes.count, admittedBytes[scan] == delimiter else { return nil }
            scan += 1
            let end = scan
            while scan < admittedBytes.count && isASCIISpace(admittedBytes[scan]) {
                try cursor.budget.step(.framing); scan += 1
            }
            while scan < admittedBytes.count && admittedBytes[scan] == 124 {
                try cursor.budget.step(.framing); scan += 1
                while scan < admittedBytes.count && isASCIISpace(admittedBytes[scan]) {
                    try cursor.budget.step(.framing); scan += 1
                }
                let nameStart = scan
                while scan < admittedBytes.count {
                    try cursor.budget.step(.framing)
                    let byte = admittedBytes[scan]
                    if (65...90).contains(byte) || (97...122).contains(byte) ||
                        (scan > nameStart && (48...57).contains(byte)) || byte == 95 || byte == 45 {
                        scan += 1
                    } else { break }
                }
                guard scan > nameStart else { return nil }
                while scan < admittedBytes.count && isASCIISpace(admittedBytes[scan]) {
                    try cursor.budget.step(.framing); scan += 1
                }
            }
            guard scan == admittedBytes.count - 2, pair(scan, 125, 125) else { return nil }
            return (end, scan)
        }
        func visible(_ range: Range<Int>, left: Bool, right: Bool) throws -> Range<Int> {
            var lower = range.lowerBound, upper = range.upperBound
            if left {
                while lower < upper && isASCIISpace(cursor.bytes[lower]) {
                    try cursor.budget.step(.framing); lower += 1
                }
            }
            if right {
                while upper > lower && isASCIISpace(cursor.bytes[upper - 1]) {
                    try cursor.budget.step(.framing); upper -= 1
                }
            }
            return lower..<upper
        }
        func directiveName(_ lower: Int, upper: Int? = nil, stopAtLF: Bool = false) throws -> (word: String, end: Int)? {
            var position = lower
            let limit = upper ?? cursor.bytes.count
            while position < limit, let byte = cursor.byte(at: position), isASCIISpace(byte) {
                if stopAtLF && byte == 10 { return nil }
                try cursor.budget.step(.framing); position += 1
            }
            guard position < limit, let byte = cursor.byte(at: position) else { return nil }
            if byte == 35 { return ("#", position + 1) }
            guard identifierStart(byte) else { return nil }
            let start = position
            while position < limit, let byte = cursor.byte(at: position) {
                let dash = byte == 45 && position + 1 < limit && cursor.byte(at: position + 1).map(identifierStart) == true
                guard identifierStart(byte) || (48...57).contains(byte) || dash else { break }
                try cursor.budget.step(.framing); position += 1
            }
            return (String(decoding: cursor.bytes[start..<position], as: UTF8.self), position)
        }
        struct OpaqueHeader {
            let start: Int
            let end: Int
            let bodyEnd: Int
            let leftTrim: Bool
            let rightTrim: Bool
        }
        func opaqueHeader(nameEnd: Int, forbidNested: Bool, quoteAware: Bool = false,
                          inlineComment: Bool = false) throws -> OpaqueHeader {
            let start = cursor.position
            let leftTrim = cursor.byte(at: start + 2) == 45
            try cursor.advance(); try cursor.advance()
            if leftTrim { try cursor.advance() }
            let bodyStart = cursor.position
            while cursor.position < nameEnd { try cursor.advance() }
            // Inline comment markup begins after the first hash and
            // leading whitespace. Subsequent nonempty lines must start
            // with their own hash. Preserve the original lexer opening
            // token for the public typed rejection; never parse the body.
            if inlineComment {
                while let byte = cursor.current, isASCIISpace(byte) { try cursor.advance() }
            }
            let inlineMarkupStart = cursor.position
            var quote: UInt8?
            while let byte = cursor.current {
                let position = cursor.position
                if let delimiter = quote {
                    try cursor.advance()
                    if byte == delimiter { quote = nil }
                    continue
                }
                if pair(position, 37, 125) {
                    let rightTrim = position > bodyStart && cursor.bytes[position - 1] == 45
                    let bodyEnd = position - (rightTrim ? 1 : 0)
                    try cursor.advance(); try cursor.advance()
                    return OpaqueHeader(start: start, end: cursor.position, bodyEnd: bodyEnd,
                                        leftTrim: leftTrim, rightTrim: rightTrim)
                }
                if inlineComment && byte == 10 {
                    try cursor.advance()
                    while let next = cursor.current, isASCIISpace(next) { try cursor.advance() }
                    let next = cursor.position
                    if let first = cursor.current, first != 35,
                       !pair(next, 37, 125), !(first == 45 && pair(next + 1, 37, 125)) {
                        try Task.checkCancellation()
                        try cursor.budget.step(.validation)
                        let location = try cursor.coordinates(at: inlineMarkupStart)
                        let opening = Token(type: .comment, position: inlineMarkupStart,
                                            line: location.line, column: location.column)
                        throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                            reason: .lexical(.invalidInlineComment(opening: opening)))
                    }
                    continue
                }
                if quoteAware && (byte == 39 || byte == 34) { quote = byte }
                else if quoteAware && (pair(position, 123, 123) || pair(position, 123, 37)) {
                    throw SPFailure.syntax("Ambiguous nested opener", position)
                } else if forbidNested && pair(position, 123, 37) {
                    throw SPFailure.syntax("Ambiguous nested directive", position)
                }
                try cursor.advance()
            }
            throw SPFailure.syntax(forbidNested ? "Unclosed opaque directive" : "Unclosed owned frame", start)
        }
        // Rejection-only proof for a genuine doc opener with one simple
        // invalid identifier. The rest of the original source must be
        // plain text, one genuine plain enddoc, then plain text. Otherwise
        // later lexical precedence has not been established. No tape or
        // payload is returned for the malformed opener in either path.
        func rejectSimpleDocMarkup(opening: OpaqueHeader, tokenStart: Int) throws {
            var position = tokenStart
            let end = opening.bodyEnd
            guard position < end,
                  (65...90).contains(admittedBytes[position]) ||
                  (97...122).contains(admittedBytes[position]) || admittedBytes[position] == 95 else { return }
            while position < end {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[position]
                if (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 95 {
                    position += 1
                } else { break }
            }
            let word = String(decoding: admittedBytes[tokenStart..<position], as: UTF8.self)
            guard SOFilterNameGrammar.headerKeyword(word) == nil, word != "doc", word != "enddoc" else { return }
            while position < end && isASCIISpace(admittedBytes[position]) {
                try cursor.budget.step(.framing); position += 1
            }
            guard position == end else { return }
            position = opening.end
            while position < admittedBytes.count {
                try cursor.budget.step(.framing)
                if admittedBytes[position] == 123 || admittedBytes[position] == 125 { break }
                position += 1
            }
            guard pair(position, 123, 37),
                  let closing = try directiveName(position + 2), closing.word == "enddoc" else { return }
            position = closing.end
            while position < admittedBytes.count && isASCIISpace(admittedBytes[position]) {
                try cursor.budget.step(.framing); position += 1
            }
            guard pair(position, 37, 125) else { return }
            position += 2
            while position < admittedBytes.count {
                try cursor.budget.step(.framing)
                guard admittedBytes[position] != 123 && admittedBytes[position] != 125 else { return }
                position += 1
            }
            try Task.checkCancellation()
            try cursor.budget.step(.validation)
            let openingLocation = try cursor.coordinates(at: opening.start)
            let tokenLocation = try cursor.coordinates(at: tokenStart)
            let originalOpening = Token(type: .tagStart, position: opening.start, line: openingLocation.line,
                                        column: openingLocation.column, trimLeft: opening.leftTrim)
            let token = Token(type: .identifier(InlineString(word)), position: tokenStart,
                              line: tokenLocation.line, column: tokenLocation.column)
            throw SORejectedDocBlock(opening: originalOpening, bodyStart: opening.end, nested: false,
                                     identity: diagnosticIdentity, invalidMarkupToken: token)
        }

        // Bounded multiline owner proof. The retained Swift parser transforms
        // a plain echo line inside raw into literal "{{ operand }}" text.
        // Prove only this simple shape, in the original admitted byte owner.
        // No rewrite, secondary lexer, expression, or child authority is
        // constructed for the inert line. The proof deliberately refuses
        // CR, complex markup, nested opaque owners, and ambiguous suffixes.
        func trimmedLiquidLine(_ range: Range<Int>) throws -> Range<Int> {
            var lower = range.lowerBound, upper = range.upperBound
            while lower < upper && (admittedBytes[lower] == 32 || admittedBytes[lower] == 9) {
                try cursor.budget.step(.framing); lower += 1
            }
            while lower < upper && (admittedBytes[upper - 1] == 32 || admittedBytes[upper - 1] == 9) {
                try cursor.budget.step(.framing); upper -= 1
            }
            return lower..<upper
        }
        func nextLiquidProofLine(from start: Int, end: Int) throws -> (line: Range<Int>, next: Int) {
            var position = start
            while position < end {
                try cursor.budget.step(.framing)
                if admittedBytes[position] == 10 { break }
                position += 1
            }
            return (start..<position, position < end ? position + 1 : end)
        }
        func liquidProofWord(_ range: Range<Int>, _ word: String) throws -> Bool {
            guard range.count == word.utf8.count else { return false }
            if !range.isEmpty { try cursor.budget.step(.framing, by: range.count) }
            return admittedBytes[range].elementsEqual(word.utf8)
        }
        func simpleLiquidEcho(_ untrimmed: Range<Int>) throws -> Range<Int>? {
            let line = try trimmedLiquidLine(untrimmed)
            guard line.count > 5, line.count <= 256,
                  try liquidProofWord(line.lowerBound..<(line.lowerBound + 5), "echo ") else { return nil }
            var p = line.lowerBound + 5
            while p < line.upperBound && (admittedBytes[p] == 32 || admittedBytes[p] == 9) {
                try cursor.budget.step(.framing); p += 1
            }
            return try simpleLiquidLookup(p..<line.upperBound)
        }
        // Shared simple original lookup proof, with unchanged accounting
        // for the previously admitted single-echo path.
        func simpleLiquidLookup(_ range: Range<Int>) throws -> Range<Int>? {
            var p = range.lowerBound
            let operand = p
            func asciiStart(_ byte: UInt8) -> Bool {
                (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
            }
            while p < range.upperBound {
                guard asciiStart(admittedBytes[p]) else { return nil }
                let component = p
                while p < range.upperBound {
                    try cursor.budget.step(.framing)
                    let byte = admittedBytes[p]
                    guard asciiStart(byte) || (48...57).contains(byte) else { break }
                    p += 1
                }
                guard p - component <= 64 else { return nil }
                let word = String(decoding: admittedBytes[component..<p], as: UTF8.self)
                guard SOFilterNameGrammar.headerKeyword(word) == nil,
                      !["doc", "enddoc", "raw", "endraw", "comment", "endcomment",
                        "ifchanged", "endifchanged", "true", "false", "nil", "null",
                        "blank", "empty"].contains(word) else { return nil }
                if p == range.upperBound { return operand..<p }
                guard admittedBytes[p] == 46 else { return nil }
                try cursor.budget.step(.framing); p += 1
                guard p < range.upperBound else { return nil }
            }
            return nil
        }
        func simpleLiquidSuffix(from start: Int, end: Int) throws -> Bool {
            var p = start
            while p < end {
                let item = try nextLiquidProofLine(from: p, end: end)
                let trimmed = try trimmedLiquidLine(item.line)
                if !trimmed.isEmpty, try simpleLiquidEcho(item.line) == nil { return false }
                p = item.next
            }
            return true
        }
        // Safe statement-shaped line witnesses used for the compatibility
        // projection only. These are not AST reads and grant no authority.
        // The existing executable assignment/echo parser remains sole owner
        // of surrounding actual statements.
        func simpleLiquidAssignment(_ untrimmed: Range<Int>) throws -> Range<Int>? {
            let line = try trimmedLiquidLine(untrimmed)
            guard line.count > 7, line.count <= 256,
                  try liquidProofWord(line.lowerBound..<(line.lowerBound + 7), "assign ") else { return nil }
            var p = line.lowerBound + 7
            while p < line.upperBound && (admittedBytes[p] == 32 || admittedBytes[p] == 9) {
                try cursor.budget.step(.framing); p += 1
            }
            let target = p
            while p < line.upperBound {
                try cursor.budget.step(.framing)
                let byte = admittedBytes[p]
                if byte == 61 || byte == 32 || byte == 9 { break }
                p += 1
            }
            guard p > target, try simpleLiquidLookup(target..<p) != nil else { return nil }
            for index in target..<p {
                try cursor.budget.step(.framing)
                guard admittedBytes[index] != 46 else { return nil }
            }
            while p < line.upperBound && (admittedBytes[p] == 32 || admittedBytes[p] == 9) {
                try cursor.budget.step(.framing); p += 1
            }
            guard p < line.upperBound, admittedBytes[p] == 61 else { return nil }
            try cursor.budget.step(.framing); p += 1
            while p < line.upperBound && (admittedBytes[p] == 32 || admittedBytes[p] == 9) {
                try cursor.budget.step(.framing); p += 1
            }
            guard try simpleLiquidLookup(p..<line.upperBound) != nil else { return nil }
            return line
        }
        // Count lines from the first significant token in the legacy body
        // presentation. Empty leading lines are not part of markupStart.
        // A nil result is a failed proof, not a syntax classification.
        func simpleLiquidSequence(_ range: Range<Int>) throws -> Int? {
            var p = range.lowerBound, count = 0
            var started = false
            while p < range.upperBound {
                let item = try nextLiquidProofLine(from: p, end: range.upperBound)
                let trimmed = try trimmedLiquidLine(item.line)
                if !trimmed.isEmpty {
                    if try simpleLiquidEcho(item.line) == nil {
                        guard try simpleLiquidAssignment(item.line) != nil else { return nil }
                    }
                    started = true
                }
                if started { count += 1 }
                p = item.next
            }
            return count
        }
        // A complete protected owner can contain any number of the proven
        // original simple lines, rather than a single echo. Never recurse
        // or execute a child. Complex markup/CR/comment rewrites and
        // ambiguous or mismatched closing lines remain open obligations.
        typealias LiquidOpaqueOwner = (close: Range<Int>, next: Int, fragments: [SOLiquidRawFragment])
        func extendedLiquidOpaque(from start: Int, end: Int, kind: String) throws -> LiquidOpaqueOwner? {
            var p = start
            var fragments: [SOLiquidRawFragment] = []
            while p < end {
                let item = try nextLiquidProofLine(from: p, end: end)
                let trimmed = try trimmedLiquidLine(item.line)
                if try liquidProofWord(trimmed, "end" + kind) {
                    return (item.line, item.next, fragments)
                }
                let fragment: SOLiquidRawFragment
                if trimmed.isEmpty {
                    fragment = .blank(trimmed)
                } else if let operand = try simpleLiquidEcho(item.line) {
                    fragment = .output(operand)
                } else if let markup = try simpleLiquidAssignment(item.line) {
                    fragment = .tag(markup)
                } else { return nil }
                try cursor.budget.step(.framing)
                if kind == "raw" { fragments.append(fragment) }
                p = item.next
            }
            return nil
        }
        // One invocation-local plan proves an entire compatible sequence
        // (ordinary simple statements interleaved with protected owners).
        // A later protected block reuses its own entry; never rescan the
        // whole body per owner or issue any executable payload from a plan.
        func extendedLiquidOwnerPlan(_ body: Range<Int>) throws -> [Int: LiquidOpaqueOwner]? {
            var p = body.lowerBound
            var owners: [Int: LiquidOpaqueOwner] = [:]
            while p < body.upperBound {
                let item = try nextLiquidProofLine(from: p, end: body.upperBound)
                let trimmed = try trimmedLiquidLine(item.line)
                if trimmed.isEmpty { p = item.next; continue }
                var kind: String?
                for word in ["doc", "raw"] {
                    if try liquidProofWord(trimmed, word) { kind = word; break }
                }
                if let kind {
                    guard let owner = try extendedLiquidOpaque(from: item.next, end: body.upperBound, kind: kind),
                          owner.next > p else { return nil }
                    try cursor.budget.step(.framing)
                    owners[p] = owner
                    p = owner.next
                } else {
                    if try simpleLiquidEcho(item.line) == nil {
                        guard try simpleLiquidAssignment(item.line) != nil else { return nil }
                    }
                    p = item.next
                }
            }
            return owners
        }
        func isolatedNumericLiquidContinuation(parent: Int) throws -> Bool {
            for part in parts {
                try cursor.budget.step(.framing)
                if part.role == .text || part.frame == parent { continue }
                guard events.indices.contains(part.frame),
                      events[part.frame].parent == parent, part.role == .statement,
                      events[part.frame].protection == .none else { return false }
            }
            for p in cursor.position..<admittedBytes.count {
                try cursor.budget.step(.framing)
                guard admittedBytes[p] != 123 && admittedBytes[p] != 125 else { return false }
            }
            return true
        }
        func isolatedNumericLiquidOwner() throws -> Bool {
            // The legacy document lexer runs before the nested liquid
            // parser. Do not mask an earlier or later executable owner.
            for part in parts.dropLast() {
                try cursor.budget.step(.framing)
                guard part.role == .text else { return false }
            }
            for p in cursor.position..<admittedBytes.count {
                try cursor.budget.step(.framing)
                guard admittedBytes[p] != 123 && admittedBytes[p] != 125 else { return false }
            }
            return true
        }

        // The liquid header is already structurally bounded. A second,
        // explicitly charged traversal issues only line-owned statements;
        // it does not rewrite source or rescan an independent document.
        func liquidStatements(_ body: Range<Int>, parent: Int) throws {
            var start = body.lowerBound
            var comments: [(slot: Int, line: Range<Int>, parent: Int)] = []
            var priorContent = false
            var extendedOwners: [Int: LiquidOpaqueOwner]?
            while start < body.upperBound {
                var tag = try directiveName(start, upper: body.upperBound, stopAtLF: true)
                let inert = !comments.isEmpty || tag?.word == "#"
                var statementStart = start
                var position = start
                var quote: (Int, UInt8)?
                var quotes: [Range<Int>] = []
                while position < body.upperBound {
                    try cursor.budget.step(.framing)
                    let byte = cursor.bytes[position]
                    if let active = quote {
                        if byte == active.1 { quotes.append(active.0..<(position + 1)); quote = nil }
                    } else if byte == 10 { break }
                    else if !inert && (byte == 39 || byte == 34) { quote = (position, byte) }
                    position += 1
                }
                let line = start..<position
                let next = position < body.upperBound ? position + 1 : body.upperBound
                if comments.isEmpty, tag?.word == "liquid" {
                    // Retain original nested liquid prefixes on a physical
                    // line. Reuse its innermost leaf extent. Prefixes cannot
                    // open/close enclosing blocks or mint a new parser.
                    var levels = 0
                    while let current = tag, current.word == "liquid" {
                        levels += 1
                        guard levels < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                        try cursor.budget.step(.validation)
                        statementStart = current.end
                        tag = try directiveName(statementStart, upper: line.upperBound, stopAtLF: true)
                    }
                    if tag == nil {
                        var tail = statementStart
                        while tail < line.upperBound && isASCIISpace(admittedBytes[tail]) {
                            try cursor.budget.step(.framing); tail += 1
                        }
                        guard tail == line.upperBound else { throw SPFailure.unsupported("liquid nested statement", tail) }
                        start = next
                        continue
                    }
                    guard let nested = tag, ["echo", "assign", "increment", "decrement", "include", "render", "cycle"].contains(nested.word) else {
                        throw SPFailure.unsupported("liquid nested nonleaf", statementStart)
                    }
                }
                if let tag {
                    // Only the first significant line can enter this
                    // bounded compatibility tranche. A failed proof leaves
                    // the existing unsupported/ordinary owner path intact.
                    if !priorContent && comments.isEmpty && (tag.word == "doc" || tag.word == "raw"),
                       try liquidProofWord(trimmedLiquidLine(line), tag.word),
                       next < body.upperBound {
                        let inner = try nextLiquidProofLine(from: next, end: body.upperBound)
                        if inner.next < body.upperBound, let operand = try simpleLiquidEcho(inner.line) {
                            let close = try nextLiquidProofLine(from: inner.next, end: body.upperBound)
                            if try liquidProofWord(trimmedLiquidLine(close.line), "end" + tag.word),
                               try simpleLiquidSuffix(from: close.next, end: body.upperBound) {
                                try Task.checkCancellation()
                                let raw = tag.word == "raw"
                                let slot = events.count
                                try cursor.budget.step(.framing)
                                var event = SOFrameEvent(complete: line.lowerBound..<close.line.upperBound,
                                    body: next..<close.line.lowerBound, parent: parent,
                                    protection: raw ? .raw : .doc, leftTrim: false, rightTrim: false)
                                event.role = raw ? .raw : .opaque
                                events.append(event)
                                parts.append(SOFramePart(role: event.role, frame: slot, visible: nil,
                                    sourceIdentity: cursor.identity, tapeIdentity: identity,
                                    liquidRawFragments: raw ? [.output(operand)] : nil))
                                priorContent = true
                                start = close.next
                                continue
                            }
                        }
                    }
                    // Keep the already qualified single-line path above
                    // with identical work. Its successor uses the same
                    // protected event and literal projection for a sequence.
                    if comments.isEmpty && (tag.word == "doc" || tag.word == "raw"),
                       try liquidProofWord(trimmedLiquidLine(line), tag.word),
                       next < body.upperBound {
                        if extendedOwners == nil {
                            extendedOwners = try extendedLiquidOwnerPlan(body)
                        }
                        if let owner = extendedOwners?[line.lowerBound] {
                            try Task.checkCancellation()
                            let raw = tag.word == "raw", slot = events.count
                            try cursor.budget.step(.framing)
                            var event = SOFrameEvent(complete: line.lowerBound..<owner.close.upperBound,
                                body: next..<owner.close.lowerBound, parent: parent,
                                protection: raw ? .raw : .doc, leftTrim: false, rightTrim: false)
                            event.role = raw ? .raw : .opaque
                            events.append(event)
                            parts.append(SOFramePart(role: event.role, frame: slot, visible: nil,
                                sourceIdentity: cursor.identity, tapeIdentity: identity,
                                liquidRawFragments: raw ? owner.fragments : nil))
                            priorContent = true
                            start = owner.next
                            continue
                        }
                        // A failed protected-body proof cannot leak inner
                        // statements into the ordinary executable grammar.
                        throw SPFailure.unsupported("liquid statement \(tag.word)", start)
                    }
                    priorContent = true
                    if tag.word == "comment" {
                        guard comments.count < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                        let slot = events.count, owner = comments.last?.slot ?? parent
                        try cursor.budget.step(.framing)
                        events.append(SOFrameEvent(complete: line.lowerBound..<line.lowerBound, body: line.lowerBound..<line.lowerBound,
                            parent: owner, protection: .comment, leftTrim: false, rightTrim: false))
                        comments.append((slot, line, owner))
                    } else if tag.word == "endcomment" {
                        guard let block = comments.popLast() else { throw SPFailure.syntax("Unexpected endcomment", tag.end - tag.word.utf8.count) }
                        var event = SOFrameEvent(complete: block.line.lowerBound..<position, body: block.line.upperBound..<start,
                            parent: block.parent, protection: .comment, leftTrim: false, rightTrim: false)
                        event.role = .nestedComment; events[block.slot] = event
                    } else if comments.isEmpty {
                        let slot = events.count
                        try cursor.budget.step(.framing)
                        var event = SOFrameEvent(complete: line, body: statementStart..<line.upperBound, parent: parent,
                            protection: tag.word == "#" ? .inlineComment : .none, leftTrim: false, rightTrim: false)
                        event.role = tag.word == "#" ? .inlineComment : .statement
                        events.append(event)
                        if tag.word != "#" {
                            for range in quotes {
                                try cursor.budget.step(.framing)
                                var quoted = SOFrameEvent(complete: range, body: (range.lowerBound + 1)..<(range.upperBound - 1), parent: slot,
                                    protection: .quoted, leftTrim: false, rightTrim: false)
                                quoted.role = .quoted; events.append(quoted)
                            }
                            parts.append(SOFramePart(role: .statement, frame: slot, visible: nil,
                                                     sourceIdentity: cursor.identity, tapeIdentity: identity))
                        }
                    }
                } else if comments.isEmpty {
                    var position = line.lowerBound
                    while position < line.upperBound && isASCIISpace(cursor.bytes[position]) {
                        try cursor.budget.step(.framing); position += 1
                    }
                    if position != line.upperBound {
                        if !priorContent {
                            let trimmed = try trimmedLiquidLine(line)
                            // At most nine ASCII decimal digits: exact
                            // integer conversion, no float/overflow precedence.
                            if !trimmed.isEmpty && trimmed.count <= 9 &&
                                (trimmed.count == 1 || admittedBytes[trimmed.lowerBound] != 48) {
                                var number = 0
                                var numeric = true
                                for p in trimmed {
                                    try cursor.budget.step(.framing)
                                    let byte = admittedBytes[p]
                                    guard (48...57).contains(byte) else { numeric = false; break }
                                    number = number * 10 + Int(byte - 48)
                                }
                                if numeric,
                                   try simpleLiquidSuffix(from: next, end: body.upperBound),
                                   try isolatedNumericLiquidOwner() {
                                    try Task.checkCancellation()
                                    throw SORejectedLiquidLine(value: Double(number), offset: trimmed.lowerBound,
                                                               identity: diagnosticIdentity)
                                }
                            }
                        } else {
                            let trimmed = try trimmedLiquidLine(line)
                            // Same finite safe decimal proof as the isolated
                            // case. Keep earlier assembly/limit precedence:
                            // mint only an inert rejection part in source order.
                            if !trimmed.isEmpty && trimmed.count <= 9 &&
                                (trimmed.count == 1 || admittedBytes[trimmed.lowerBound] != 48) {
                                var number = 0
                                var numeric = true
                                for p in trimmed {
                                    try cursor.budget.step(.framing)
                                    let byte = admittedBytes[p]
                                    guard (48...57).contains(byte) else { numeric = false; break }
                                    number = number * 10 + Int(byte - 48)
                                }
                                if numeric,
                                   let prefixLines = try simpleLiquidSequence(body.lowerBound..<line.lowerBound),
                                   prefixLines > 0,
                                   try simpleLiquidSuffix(from: next, end: body.upperBound),
                                   try isolatedNumericLiquidContinuation(parent: parent) {
                                    try Task.checkCancellation()
                                    let slot = events.count
                                    try cursor.budget.step(.framing)
                                    var event = SOFrameEvent(complete: line, body: line, parent: parent,
                                        protection: .inertTag, leftTrim: false, rightTrim: false)
                                    event.role = .statement
                                    events.append(event)
                                    parts.append(SOFramePart(role: .statement, frame: slot, visible: nil,
                                        sourceIdentity: cursor.identity, tapeIdentity: identity,
                                        liquidNumericBoundary: .init(token: trimmed, value: Double(number),
                                                                     legacyLine: prefixLines + 1)))
                                    start = next
                                    continue
                                }
                            }
                        }
                        throw SPFailure.unsupported("liquid statement", start)
                    }
                }
                start = next
            }
            if let block = comments.last { throw SPFailure.syntax("'comment' tag was never closed", block.line.lowerBound) }
        }

        do {
        while cursor.position < cursor.bytes.count {
            let start = cursor.position
            try cursor.budget.step(.markers)
            if pair(start, 123, 123) || pair(start, 123, 37) {
                let isOutput = pair(start, 123, 123)
                let openingBody = start + 2 + (cursor.byte(at: start + 2) == 45 ? 1 : 0)
                let tag = isOutput ? nil : try directiveName(openingBody)
                if let tag, tag.word == "#" {
                    let header = try opaqueHeader(nameEnd: tag.end, forbidNested: false, inlineComment: true)
                    if header.leftTrim, parts.last?.role == .text, let range = parts.last?.visible {
                        parts[parts.count - 1].visible = try visible(range, left: false, right: true)
                    }
                    try cursor.budget.step(.framing)
                    var event = SOFrameEvent(complete: start..<cursor.position, body: openingBody..<header.bodyEnd, parent: nil,
                        protection: .inlineComment, leftTrim: header.leftTrim, rightTrim: header.rightTrim)
                    event.role = .opaque
                    let index = events.count; events.append(event)
                    parts.append(SOFramePart(role: .opaque, frame: index, visible: nil,
                                             sourceIdentity: cursor.identity, tapeIdentity: identity))
                    trimNext = header.rightTrim
                    continue
                }
                if let tag, ["endraw", "endcomment", "enddoc"].contains(tag.word) {
                    // A standalone opaque closer cannot open a block or
                    // mint a payload. Preserve the legacy public projection
                    // for the plain, completely bounded closing directive.
                    var tail = tag.end
                    while tail < admittedBytes.count && isASCIISpace(admittedBytes[tail]) {
                        try cursor.budget.step(.framing); tail += 1
                    }
                    if pair(tail, 37, 125) {
                        while cursor.position < tail + 2 { try cursor.advance() }
                        try Task.checkCancellation()
                        if tag.word == "enddoc" {
                            throw LiquidError.syntax(message: "Unknown tag 'enddoc'", line: nil, column: nil)
                        }
                        throw SPFailure.syntax("Unknown tag '\(tag.word)'", tag.end - tag.word.utf8.count)
                    }
                    throw SPFailure.syntax("Unexpected closing directive", start)
                }
                if let tag, tag.word == "raw" || tag.word == "comment" || tag.word == "doc" {
                    let root = events.count
                    try cursor.budget.step(.framing)
                    events.append(SOFrameEvent(complete: start..<start, body: start..<start, parent: nil,
                                               protection: tag.word == "raw" ? .raw : tag.word == "doc" ? .doc : .comment,
                                               leftTrim: openingBody - start == 3, rightTrim: false))
                    let opening = try opaqueHeader(nameEnd: tag.end, forbidNested: false, quoteAware: tag.word == "doc")
                    if tag.word == "doc" || tag.word == "raw" {
                        var position = tag.end
                        while position < opening.bodyEnd && isASCIISpace(cursor.bytes[position]) {
                            try cursor.budget.step(.framing); position += 1
                        }
                        if position != opening.bodyEnd {
                            if tag.word == "doc" {
                                try rejectSimpleDocMarkup(opening: opening, tokenStart: position)
                                throw SPFailure.syntax("Syntax Error in 'doc' - Valid syntax: {% doc %}{% enddoc %}", start)
                            }
                            let at = try cursor.coordinates(at: start)
                            let originalOpening = Token(type: .tagStart, position: start, line: at.line,
                                column: at.column, trimLeft: opening.leftTrim)
                            var firstToken: Token?
                            if let word = try directiveName(position, upper: opening.bodyEnd),
                               word.word != "#", SOFilterNameGrammar.headerKeyword(word.word) == nil {
                                let tokenAt = try cursor.coordinates(at: position)
                                firstToken = Token(type: .identifier(InlineString(word.word)), position: position,
                                    line: tokenAt.line, column: tokenAt.column)
                            }
                            try cursor.budget.step(.validation)
                            try Task.checkCancellation()
                            throw SORejectedDocBlock(opening: originalOpening, bodyStart: opening.end,
                                nested: false, identity: diagnosticIdentity, invalidMarkupToken: firstToken,
                                kind: "raw", invalidMarkup: true)
                        }
                    }
                    if opening.leftTrim, parts.last?.role == .text, let range = parts.last?.visible {
                        parts[parts.count - 1].visible = try visible(range, left: false, right: true)
                    }
                    var blocks: [(word: String, start: Int, bodyStart: Int, slot: Int, leftTrim: Bool)] =
                        [(tag.word, start, opening.end, root, opening.leftTrim)]
                    var apparentOutputStart: Int?
                    var closing: OpaqueHeader?
                    while cursor.position < cursor.bytes.count && !blocks.isEmpty {
                        try cursor.budget.step(.markers)
                        let active = blocks[blocks.count - 1]
                        let position = cursor.position
                        if active.word == "comment" {
                            if apparentOutputStart != nil {
                                if pair(position, 123, 37) {
                                    // An apparent output which never closed
                                    // cannot grant an endcomment boundary.
                                    throw SPFailure.syntax("'comment' tag was never closed", active.start)
                                }
                                if cursor.current == 39 || cursor.current == 34 {
                                    let quoteStart = position, delimiter = cursor.current!
                                    try cursor.advance()
                                    while let byte = cursor.current, byte != delimiter { try cursor.advance() }
                                    guard cursor.current != nil else { throw SPFailure.syntax("Unclosed quoted comment text", quoteStart) }
                                    try cursor.advance()
                                    try cursor.budget.step(.framing)
                                    var quote = SOFrameEvent(complete: quoteStart..<cursor.position, body: (quoteStart + 1)..<(cursor.position - 1),
                                        parent: active.slot, protection: .quoted, leftTrim: false, rightTrim: false)
                                    quote.role = .quoted; events.append(quote)
                                    continue
                                }
                                if cursor.current == 125 {
                                    apparentOutputStart = nil
                                    try cursor.advance(); continue
                                }
                                // All four bytes below participate in the
                                // apparent-output state machine. Advance the
                                // intervening bytes in place, retaining each
                                // marker and framing debit in its old order.
                                if cursor.current == 123 { try cursor.advance(); continue }
                                try cursor.advance()
                                while let byte = cursor.current,
                                      byte != 123 && byte != 125 && byte != 34 && byte != 39 {
                                    try cursor.budget.step(.markers)
                                    try cursor.advance()
                                }
                                continue
                            }
                            if pair(position, 123, 123) {
                                if pair(position + 1, 123, 37) { throw SPFailure.syntax("Ambiguous overlapping opener in comment", position) }
                                apparentOutputStart = position
                                try cursor.advance(); try cursor.advance(); continue
                            }
                        }
                        guard pair(position, 123, 37) else { try cursor.advance(); continue }
                        let lower = position + 2 + (cursor.byte(at: position + 2) == 45 ? 1 : 0)
                        guard let child = try directiveName(lower) else {
                            while cursor.position < lower && cursor.current != nil { try cursor.advance() }
                            continue
                        }
                        if active.word == "doc" && child.word == "doc" {
                            // A name alone is not proof of a nested tag.
                            // The retained EOF case has no public original
                            // nested opener or mapped diagnostic extent.
                            var probe = child.end
                            while probe < admittedBytes.count {
                                try cursor.budget.step(.validation)
                                if pair(probe, 37, 125) || admittedBytes[probe] == 123 || admittedBytes[probe] == 125 { break }
                                probe += 1
                            }
                            if probe == admittedBytes.count {
                                try Task.checkCancellation()
                                throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                                    reason: .lexical(.unclosedDelimiter("doc", position: active.bodyStart)))
                            }
                            try rejectDocBlock(openingStart: active.start, bodyStart: active.bodyStart,
                                               leftTrim: active.leftTrim, nested: true)
                        }
                        let isClose = child.word == "end" + active.word
                        if isClose || (active.word == "comment" && (child.word == "comment" || child.word == "raw")) {
                            if isClose && active.word == "raw" {
                                // A raw closer immediately followed by
                                // another original opener is an incomplete
                                // candidate, not an actual terminator.
                                var probe = child.end
                                while probe < admittedBytes.count && isASCIISpace(admittedBytes[probe]) {
                                    try cursor.budget.step(.framing); probe += 1
                                }
                                if pair(probe, 123, 37) {
                                    while cursor.position < probe { try cursor.advance() }
                                    continue
                                }
                            }
                            // A nested comment opener/closer consumes inert
                            // markup through its first complete terminator,
                            // matching the retained comment skipper. Any
                            // apparent tag opener in that markup is data;
                            // it cannot issue an executable frame or close
                            // another owner. Raw boundaries stay unchanged.
                            let directive = try opaqueHeader(nameEnd: child.end,
                                forbidNested: !(active.word == "comment" && child.word != "raw"))
                            if isClose {
                                blocks.removeLast()
                                if blocks.isEmpty { closing = directive; break }
                                let parent = blocks[blocks.count - 1].slot
                                var finished = SOFrameEvent(complete: active.start..<cursor.position, body: active.bodyStart..<directive.start, parent: parent,
                                    protection: active.word == "raw" ? .raw : .comment, leftTrim: active.leftTrim, rightTrim: directive.rightTrim)
                                finished.role = active.word == "raw" ? .nestedRaw : .nestedComment
                                events[active.slot] = finished
                            } else {
                                guard blocks.count < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                                let slot = events.count
                                try cursor.budget.step(.framing)
                                events.append(SOFrameEvent(complete: position..<position, body: position..<position, parent: active.slot,
                                    protection: child.word == "raw" ? .raw : .comment, leftTrim: directive.leftTrim, rightTrim: false))
                                blocks.append((child.word, position, directive.end, slot, directive.leftTrim))
                            }
                        } else if active.word == "comment" {
                            let slot = events.count
                            let leftTrim = cursor.byte(at: position + 2) == 45
                            try cursor.budget.step(.framing)
                            events.append(SOFrameEvent(complete: position..<position, body: position..<position, parent: active.slot,
                                protection: .inertTag, leftTrim: leftTrim, rightTrim: false))
                            try cursor.advance(); try cursor.advance()
                            if leftTrim { try cursor.advance() }
                            let bodyStart = cursor.position
                            var quote: (Int, UInt8)?
                            var closed = false
                            var rightTrim = false
                            var inertBodyEnd: Int?
                            while let byte = cursor.current {
                                let here = cursor.position
                                if let activeQuote = quote {
                                    try cursor.advance()
                                    if byte == activeQuote.1 {
                                        try cursor.budget.step(.framing)
                                        var child = SOFrameEvent(complete: activeQuote.0..<cursor.position, body: (activeQuote.0 + 1)..<(cursor.position - 1),
                                            parent: slot, protection: .quoted, leftTrim: false, rightTrim: false)
                                        child.role = .quoted; events.append(child); quote = nil
                                    }
                                } else if pair(here, 37, 125) {
                                    rightTrim = here > bodyStart && cursor.bytes[here - 1] == 45
                                    inertBodyEnd = here - (rightTrim ? 1 : 0)
                                    try cursor.advance(); try cursor.advance(); closed = true; break
                                } else {
                                    if child.word != "#" {
                                        if byte == 39 || byte == 34 { quote = (here, byte) }
                                        // Inside this sealed comment's
                                        // inert tag, another apparent opener
                                        // is markup, not an executable or
                                        // nested comment owner. Only this
                                        // tag's complete terminator ends it.
                                    }
                                    try cursor.advance()
                                }
                            }
                            guard closed, let inertBodyEnd else { throw SPFailure.syntax("Unclosed owned frame", position) }
                            var inert = SOFrameEvent(complete: position..<cursor.position, body: bodyStart..<inertBodyEnd, parent: active.slot,
                                protection: .inertTag, leftTrim: leftTrim, rightTrim: rightTrim)
                            inert.role = .inertTag; events[slot] = inert
                        } else {
                            while cursor.position < child.end { try cursor.advance() }
                        }
                    }
                    guard let end = closing else {
                        let active = blocks.last!
                        if active.word == "doc" {
                            try rejectDocBlock(openingStart: active.start, bodyStart: active.bodyStart,
                                               leftTrim: active.leftTrim, nested: false)
                        }
                        if active.word == "raw" {
                            let at = try cursor.coordinates(at: active.start)
                            let originalOpening = Token(type: .tagStart, position: active.start,
                                line: at.line, column: at.column, trimLeft: active.leftTrim)
                            try cursor.budget.step(.validation)
                            try Task.checkCancellation()
                            throw SORejectedDocBlock(opening: originalOpening, bodyStart: active.bodyStart,
                                nested: false, identity: diagnosticIdentity, kind: "raw")
                        }
                        throw SPFailure.syntax("'\(active.word)' tag was never closed", active.start)
                    }
                    let body = opening.end..<end.start
                    let raw = tag.word == "raw"
                    var event = SOFrameEvent(complete: start..<cursor.position, body: body, parent: nil,
                        protection: raw ? .raw : tag.word == "doc" ? .doc : .comment,
                        leftTrim: opening.leftTrim, rightTrim: end.rightTrim)
                    event.role = raw ? .raw : .opaque
                    events[root] = event
                    parts.append(SOFramePart(role: event.role, frame: root,
                        // A raw body is verbatim. Opening left trim and
                        // closing right trim affect adjacent ordinary text,
                        // never the protected original literal bytes.
                        visible: raw ? body : nil,
                        sourceIdentity: cursor.identity, tapeIdentity: identity))
                    trimNext = end.rightTrim
                    continue
                }
                let parent = events.count
                try cursor.budget.step(.framing)
                events.append(SOFrameEvent(complete: start..<start, body: start..<start, parent: nil,
                                           protection: .none, leftTrim: openingBody - start == 3, rightTrim: false))
                try cursor.advance(); try cursor.advance()
                if openingBody - start == 3 { try cursor.advance() }
                let bodyStart = cursor.position
                var quote: (Int, UInt8)?
                var bodyEnd: Int?
                var rightTrim = false
                let isLiquid = tag?.word == "liquid"
                // Application tags with a partial reference (ADR 0004) may hold one
                // `{{ … }}` interpolation, as Jekyll's include does.
                let interpolates = !isOutput && !interpolatingTags.isEmpty && tag.map { interpolatingTags.contains($0.word) } == true
                var inlineLine = false, atLineStart = false, liquidComments = 0
                var previousClosedQuote = false
                var possibleTerminalStrayQuote = false
                var sawOutputPipe = false
                var consideredDashRawClose = false
                var crossedRawOutputClose = false
                while let byte = cursor.current {
                    let position = cursor.position
                    if let active = quote {
                        if isOutput, !consideredDashRawClose, terminalQuoteCandidate == nil,
                           openingBody - start == 2, position < admittedBytes.count - 2,
                           pair(position, 125, 125) {
                            consideredDashRawClose = true
                            if let dash = try nonterminalDashBoundary(bodyStart: bodyStart, quote: active.0,
                                                                   close: position, delimiter: active.1) {
                                terminalQuoteCandidate = SOConditionalQuoteBoundary(frame: parent, offset: active.0,
                                    close: position, laterFrameStarts: [], strict2UnmappedQuote: nil, leadingDash: dash)
                                bodyEnd = position
                                quote = nil
                                try cursor.advance(); try cursor.advance()
                                break
                            }
                        }
                        // Preserve the old physical-EOF candidate even
                        // when no filter pipe was seen (grammar must still
                        // reject it). New candidates need a prior unquoted
                        // pipe and a final executable output. A match before
                        // the raw close retains ordinary quote framing.
                        if isOutput && possibleTerminalStrayQuote && terminalQuoteCandidate == nil {
                            if pair(position, 125, 125) {
                                let tail: (starts: [Int], unmatched: Int?)?
                                if position == admittedBytes.count - 2 {
                                    tail = ([], nil)
                                } else if sawOutputPipe {
                                    tail = try conditionalTail(after: position, delimiter: active.1)
                                } else { tail = nil }
                                if let tail {
                                    terminalQuoteCandidate = SOConditionalQuoteBoundary(frame: parent, offset: active.0,
                                        close: position, laterFrameStarts: tail.starts, strict2UnmappedQuote: tail.unmatched)
                                    bodyEnd = position
                                    quote = nil
                                    try cursor.advance(); try cursor.advance()
                                    break
                                }
                            } else if byte == 124 && sawOutputPipe,
                                      let proof = try unmatchedFilterClose(from: position, delimiter: active.1) {
                                terminalQuoteCandidate = SOConditionalQuoteBoundary(frame: parent, offset: active.0,
                                    close: proof.close, laterFrameStarts: proof.starts, strict2UnmappedQuote: proof.unmatched)
                                // The original quote byte is conditional
                                // grammar evidence, not a quoted child.
                                // Continue the same frame at the pipe.
                                quote = nil
                                possibleTerminalStrayQuote = false
                                previousClosedQuote = false
                                try cursor.advance()
                                continue
                            } else if byte == 124 && sawOutputPipe,
                                      openingBody - start == 2,
                                      let proof = try pairedFilterTail(from: position, delimiter: active.1) {
                                terminalQuoteCandidate = SOConditionalQuoteBoundary(frame: parent,
                                    offset: active.0, close: proof.close, laterFrameStarts: [],
                                    strict2UnmappedQuote: nil, pairedJunkEnd: proof.end)
                                // Conditional inert bytes are never quoted
                                // children and never executable markup.
                                while cursor.position < proof.end { try cursor.advance() }
                                quote = nil
                                possibleTerminalStrayQuote = false
                                previousClosedQuote = false
                                continue
                            }
                        }
                        if isOutput && pair(position, 125, 125) { crossedRawOutputClose = true }
                        if !isASCIISpace(byte) { possibleTerminalStrayQuote = false }
                        try cursor.advance()
                        if byte == active.1 {
                            if !isLiquid {
                                try cursor.budget.step(.framing)
                                var child = SOFrameEvent(complete: active.0..<cursor.position, body: (active.0 + 1)..<(cursor.position - 1),
                                                         parent: parent, protection: .quoted, leftTrim: false, rightTrim: false)
                                child.role = .quoted
                                events.append(child)
                            }
                            quote = nil
                            previousClosedQuote = isOutput
                        }
                    } else if pair(position, isOutput ? 125 : 37, 125) {
                        let sharedTrim = isOutput && openingBody - start == 3 && position == bodyStart
                        rightTrim = sharedTrim || (position > bodyStart && cursor.bytes[position - 1] == 45)
                        bodyEnd = position - (rightTrim && !sharedTrim ? 1 : 0)
                        try cursor.advance(); try cursor.advance()
                        break
                    } else if isLiquid && byte == 10 {
                        inlineLine = false; atLineStart = true
                        try cursor.advance()
                    } else if isLiquid && atLineStart && !isASCIISpace(byte) {
                        atLineStart = false
                        let lineTag = try directiveName(position, stopAtLF: true)?.word
                        if lineTag == "comment" {
                            guard liquidComments < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                            liquidComments += 1; inlineLine = true
                        } else if lineTag == "endcomment" && liquidComments > 0 {
                            liquidComments -= 1; inlineLine = true
                        } else {
                            inlineLine = liquidComments > 0 || lineTag == "#"
                            if !inlineLine && (byte == 39 || byte == 34) { quote = (position, byte) }
                            if !inlineLine && (pair(position, 123, 123) || pair(position, 123, 37)) {
                                throw SPFailure.syntax("Ambiguous nested opener", position)
                            }
                        }
                        try cursor.advance()
                    } else {
                        if !inlineLine && liquidComments == 0 {
                            if isOutput && crossedRawOutputClose && byte == 92 {
                                try cursor.budget.step(.validation)
                                try Task.checkCancellation()
                                throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                                    reason: .lexical(.unexpectedCharacter("\\", position: position)))
                            }
                            if byte == 39 || byte == 34 {
                                possibleTerminalStrayQuote = isOutput && previousClosedQuote
                                quote = (position, byte)
                            } else if interpolates && pair(position, 123, 123) {
                                try cursor.advance(); try cursor.advance()
                                while cursor.current != nil, !pair(cursor.position, 125, 125) {
                                    if pair(cursor.position, 37, 125) || pair(cursor.position, 123, 123) {
                                        throw SPFailure.syntax("Unterminated interpolation in tag markup", position)
                                    }
                                    try cursor.advance()
                                }
                                guard cursor.current != nil else {
                                    throw SPFailure.syntax("Unterminated interpolation in tag markup", position)
                                }
                                try cursor.advance(); try cursor.advance()
                                continue
                            } else if pair(position, 123, 123) || pair(position, 123, 37) {
                                throw SPFailure.syntax("Ambiguous nested opener", position)
                            }
                            if isOutput && byte == 124 { sawOutputPipe = true }
                            if !isASCIISpace(byte) {
                                atLineStart = false
                                previousClosedQuote = false
                            }
                        }
                        try cursor.advance()
                    }
                }
                if bodyEnd == nil {
                    // No unconditional tape is published. Only a physical EOF output
                    // close agreeing with the first raw diagnostic boundary
                    // can provide this rejection-only original extent.
                    // A pipe after the unmatched quote is outside this
                    // tranche (nonterminal lax quote recovery remains open).
                    if isOutput, let active = quote, cursor.position == admittedBytes.count,
                       admittedBytes.count - bodyStart >= 2,
                       pair(admittedBytes.count - 2, 125, 125) {
                        let close = admittedBytes.count - 2
                        let upper = close - (close > bodyStart && admittedBytes[close - 1] == 45 ? 1 : 0)
                        if active.0 >= bodyStart, active.0 < upper {
                            var ambiguous = false
                            for index in (start + 2)..<close {
                                try cursor.budget.step(.validation)
                                let byte = admittedBytes[index]
                                if byte == 125 || pair(index, 123, 37) ||
                                    (index > active.0 && byte == 124) {
                                    ambiguous = true
                                    break
                                }
                            }
                            if !ambiguous {
                                let frame = DiagnosticSourceFrame(construct: start..<admittedBytes.count,
                                    markup: bodyStart..<upper, anchor: start,
                                    presentation: .outputMarkup, header: nil, headerSpelling: nil)
                                try Task.checkCancellation()
                                // The only new conditional family is a plain
                                // final output whose first token is a spaced
                                // dash followed by one unmatched quote and
                                // a simple identifier-shaped inert suffix.
                                // All prior parts must be plain text.
                                var dash: Int?
                                if terminalQuoteCandidate == nil, openingBody - start == 2, upper == close {
                                    var p = bodyStart
                                    while p < active.0 && isASCIISpace(admittedBytes[p]) {
                                        try cursor.budget.step(.framing); p += 1
                                    }
                                    if active.0 - p >= 2 && admittedBytes[p] == 45 &&
                                        isASCIISpace(admittedBytes[p + 1]) {
                                        let candidateDash = p
                                        p += 1
                                        while p < active.0 && isASCIISpace(admittedBytes[p]) {
                                            try cursor.budget.step(.framing); p += 1
                                        }
                                        if p == active.0 {
                                            p += 1
                                            let word = p
                                            while p < upper {
                                                try cursor.budget.step(.framing)
                                                let byte = admittedBytes[p]
                                                if !(65...90).contains(byte) && !(97...122).contains(byte) &&
                                                    byte != 95 && (p == word || (!(48...57).contains(byte) && byte != 46)) { break }
                                                p += 1
                                            }
                                            if p > word {
                                                while p < upper && isASCIISpace(admittedBytes[p]) {
                                                    try cursor.budget.step(.framing); p += 1
                                                }
                                                if p == upper {
                                                    var priorTextOnly = true
                                                    for part in parts {
                                                        try cursor.budget.step(.framing)
                                                        if part.role != .text && part.role != .output { priorTextOnly = false; break }
                                                    }
                                                    if priorTextOnly { dash = candidateDash }
                                                }
                                            }
                                        }
                                    }
                                }
                                if let dash {
                                    terminalQuoteCandidate = SOConditionalQuoteBoundary(frame: parent,
                                        offset: active.0, close: close, laterFrameStarts: [],
                                        strict2UnmappedQuote: nil, leadingDash: dash)
                                    bodyEnd = upper
                                } else {
                                    throw SORejectedOutputQuote(bytes: admittedBytes, frame: frame, offset: active.0,
                                                                identity: cursor.identity.diagnosticIdentity)
                                }
                            }
                        }
                    }
                }
                if bodyEnd == nil {
                    // EOF has already proved that no executable frame can
                    // be published. Locate only the raw diagnostic delimiter,
                    // never a new executable owner or alternative parse.
                    var rawClose: Int?
                    var scan = bodyStart
                    while scan + 1 < admittedBytes.count {
                        try cursor.budget.step(.validation)
                        if pair(scan, isOutput ? 125 : 37, 125) {
                            rawClose = scan; break
                        }
                        scan += 1
                    }
                    let openingPosition = try cursor.coordinates(at: start)
                    let opening = Token(type: isOutput ? .variableStart : .tagStart,
                        position: start, line: openingPosition.line, column: openingPosition.column,
                        trimLeft: openingBody - start == 3)
                    guard let close = rawClose else {
                        try Task.checkCancellation()
                        throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                            reason: .lexical(.unclosedMarkup(variable: isOutput, opening: opening)))
                    }
                    if let active = quote {
                        guard !isLiquid, active.0 < close else {
                            throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                                reason: .lexical(.unterminatedString(position: active.0)))
                        }
                        let upper = close - (close > bodyStart && admittedBytes[close - 1] == 45 ? 1 : 0)
                        var lower = bodyStart, markupEnd = upper, anchor = start
                        var header: Range<Int>?
                        var headerSpelling: String?
                        var presentation: DiagnosticContextPresentation = .outputMarkup
                        if !isOutput, let tag, tag.end <= upper {
                            header = (tag.end - tag.word.utf8.count)..<tag.end
                            headerSpelling = tag.word
                            lower = tag.end
                            while lower < upper && (admittedBytes[lower] == 32 || (9...13).contains(admittedBytes[lower])) {
                                try cursor.budget.step(.validation); lower += 1
                            }
                            anchor = lower
                            if tag.word != "echo" {
                                presentation = tag.word == "when" ? .reasonOnly : .markup
                                while markupEnd > lower && (admittedBytes[markupEnd - 1] == 32 || (9...13).contains(admittedBytes[markupEnd - 1])) {
                                    try cursor.budget.step(.validation); markupEnd -= 1
                                }
                            }
                        }
                        if active.0 >= lower && active.0 < markupEnd {
                            let frame = DiagnosticSourceFrame(construct: start..<(close + 2),
                                markup: lower..<markupEnd, anchor: anchor, presentation: presentation,
                                header: header, headerSpelling: headerSpelling)
                            throw SORejectedOutputQuote(bytes: admittedBytes, frame: frame, offset: active.0,
                                                        identity: diagnosticIdentity)
                        }
                        throw SONativeDiagnostic(sourceIdentity: diagnosticIdentity,
                            reason: .lexical(.unterminatedString(position: active.0)))
                    }
                }
                guard let endOfBody = bodyEnd else { throw SPFailure.syntax("Unclosed owned frame", start) }
                if let candidate = terminalQuoteCandidate, candidate.frame == parent {
                    // The provisional raw close is not permission to
                    // override an actual different framed delimiter.
                    guard endOfBody == candidate.close - (rightTrim ? 1 : 0),
                          cursor.position == candidate.close + 2 else {
                        throw SPFailure.syntax("Unclosed owned frame", start)
                    }
                }
                if openingBody - start == 3, parts.last?.role == .text, let range = parts.last?.visible {
                    parts[parts.count - 1].visible = try visible(range, left: false, right: true)
                }
                let ownedStart = isLiquid ? tag!.end : bodyStart
                var event = SOFrameEvent(complete: start..<cursor.position, body: ownedStart..<endOfBody,
                                         parent: nil, protection: .none, leftTrim: openingBody - start == 3,
                                         rightTrim: rightTrim)
                event.role = isOutput ? .output : isLiquid ? .liquid : .tag
                events[parent] = event
                parts.append(SOFramePart(role: event.role, frame: parent, visible: nil,
                                         sourceIdentity: cursor.identity, tapeIdentity: identity))
                if isLiquid { try liquidStatements(ownedStart..<endOfBody, parent: parent) }
                trimNext = rightTrim
            } else {
                try cursor.advanceOrdinaryRun()
                let range = start..<cursor.position
                try cursor.budget.step(.framing)
                var event = SOFrameEvent(complete: range, body: range, parent: nil, protection: .none,
                                         leftTrim: false, rightTrim: false)
                event.role = .text
                let index = events.count
                events.append(event)
                parts.append(SOFramePart(role: .text, frame: index,
                                         visible: try visible(range, left: trimNext, right: false),
                                         sourceIdentity: cursor.identity, tapeIdentity: identity))
                trimNext = false
            }
        }
        let source = try cursor.finish()
        // Indexed by parent frame + 1 (slot 0 is the root); same check as a
        // dictionary keyed by parent with default 0, without hashing. Small
        // tapes keep it on the stack.
        try withUnsafeTemporaryAllocation(of: Int.self, capacity: events.count + 1) { siblingEnds in
            siblingEnds.initialize(repeating: 0)
            for (index, event) in events.enumerated() {
                try cursor.budget.step(.validation)
                // Both extents lie on scalar boundaries of this source and
                // the body lies within the complete frame.
                guard source.isSpan(event.complete.lowerBound, event.complete.upperBound),
                      source.isSpan(event.body.lowerBound, event.body.upperBound),
                      event.complete.lowerBound <= event.body.lowerBound,
                      event.body.upperBound <= event.complete.upperBound else {
                    throw SPFailure.invalidOwnership
                }
                let parent = event.parent ?? -1
                guard parent >= -1 else { throw SPFailure.invalidOwnership }
                if parent >= 0 {
                    guard parent < index else { throw SPFailure.invalidOwnership }
                    let owner = events[parent].body
                    guard owner.lowerBound <= event.complete.lowerBound,
                          event.complete.upperBound <= owner.upperBound else { throw SPFailure.invalidOwnership }
                }
                guard siblingEnds[parent + 1] <= event.complete.lowerBound else { throw SPFailure.invalidOwnership }
                siblingEnds[parent + 1] = event.complete.upperBound
            }
        }
        if let candidate = terminalQuoteCandidate {
            try cursor.budget.step(.validation)
            guard events.indices.contains(candidate.frame) else { throw SPFailure.invalidOwnership }
            let event = events[candidate.frame]
            guard event.role == .output,
                  event.complete.upperBound == candidate.close + 2,
                  event.body.upperBound == candidate.close - (event.rightTrim ? 1 : 0),
                  event.body.contains(candidate.offset),
                  pair(candidate.close, 125, 125),
                  source.bytes[candidate.offset] == 34 || source.bytes[candidate.offset] == 39 else {
                throw SPFailure.invalidOwnership
            }
            if let dash = candidate.leadingDash {
                guard event.body.contains(dash), dash < candidate.offset,
                      source.bytes[dash] == 45, candidate.laterFrameStarts.isEmpty,
                      candidate.strict2UnmappedQuote == nil,
                      !event.leftTrim, !event.rightTrim else { throw SPFailure.invalidOwnership }
                try cursor.budget.step(.validation)
            }
            if let end = candidate.pairedJunkEnd {
                guard end > candidate.offset + 1, end <= event.body.upperBound,
                      source.bytes[end - 1] == source.bytes[candidate.offset],
                      candidate.close == source.bytes.count - 2,
                      candidate.laterFrameStarts.isEmpty,
                      candidate.leadingDash == nil, candidate.strict2UnmappedQuote == nil,
                      !event.leftTrim, !event.rightTrim else { throw SPFailure.invalidOwnership }
                try cursor.budget.step(.validation)
            }
            // Validate every exact, ordered later structural owner.
            // A plain tail contains only text. No payload grant exists
            // until the original complete output reader discharges it.
            var seen = false
            var laterCount = 0
            for part in parts {
                try cursor.budget.step(.validation)
                if part.frame == candidate.frame { seen = true }
                else if seen && part.role != .text {
                    guard candidate.laterFrameStarts.indices.contains(laterCount),
                          part.role == .output || part.role == .tag,
                          events[part.frame].parent == nil,
                          events[part.frame].complete.lowerBound == candidate.laterFrameStarts[laterCount] else {
                        throw SPFailure.invalidOwnership
                    }
                    laterCount += 1
                    if let unmatched = candidate.strict2UnmappedQuote {
                        guard part.role == .output, events[part.frame].body.contains(unmatched),
                              source.bytes[unmatched] == source.bytes[candidate.offset] else {
                            throw SPFailure.invalidOwnership
                        }
                    }
                }
            }
            guard seen, laterCount == candidate.laterFrameStarts.count else {
                throw SPFailure.invalidOwnership
            }
        }
        try Task.checkCancellation()
        return SOFrameTape(source: source, identity: identity, events: events, parts: parts,
                           terminalQuoteCandidate: terminalQuoteCandidate)
        } catch SPFailure.syntax(let message, let offset) {
            let location = try cursor.coordinates(at: offset)
            throw LiquidError.syntax(message: message, line: location.line, column: location.column)
        }
    }

    var frameCount: Int { events.count }
    var partCount: Int { parts.count }

    func event(at index: Int) throws -> SOFrameEvent {
        guard events.indices.contains(index) else { throw SPFailure.invalidOwnership }
        return events[index]
    }
    func part(at index: Int) throws -> SOFramePart {
        guard parts.indices.contains(index) else { throw SPFailure.invalidOwnership }
        return parts[index]
    }
    func ownedPayload(frame index: Int, source: SPSourceBuffer,
                      conditionalGrant: SOConditionalTailGrant? = nil) throws -> SOOwnedPayload {
        guard source.identity === self.source.identity, events.indices.contains(index) else {
            throw SPFailure.invalidOwnership
        }
        if let candidate = terminalQuoteCandidate, index > candidate.frame {
            guard let grant = conditionalGrant, grant.tape === identity,
                  grant.frame == candidate.frame else { throw SPFailure.invalidOwnership }
        }
        guard events[index].protection == .none else { throw SPFailure.invalidOwnership }
        switch events[index].role {
        case .output, .tag, .statement: break
        default: throw SPFailure.invalidOwnership
        }
        guard let range = events[index].payload,
              let span = source.span(range.lowerBound, range.upperBound) else { throw SPFailure.invalidOwnership }
        let boundary = terminalQuoteCandidate.flatMap { $0.frame == index ? $0 : nil }
        let quote = boundary?.offset
        let authority: SOOutputAuthority = events[index].role == .output
            ? .native : .none
        return SOOwnedPayload(span, plainOutputEnd: authority != .none && !events[index].rightTrim,
                              terminalStrayQuote: quote, outputAuthority: authority, nativeGrammar: true,
                              conditionalTape: boundary == nil ? nil : identity, conditionalBoundary: boundary)
    }
    func executablePayload(frame index: Int, source: SPSourceBuffer) throws -> SPSourceSpan {
        guard terminalQuoteCandidate.map({ index < $0.frame }) ?? true,
              source.identity === self.source.identity, events.indices.contains(index),
              let range = events[index].payload, let span = source.span(range.lowerBound, range.upperBound) else {
            throw SPFailure.invalidOwnership
        }
        return span
    }
    func effectiveText(part: SOFramePart, source: SPSourceBuffer) throws -> SPSourceSpan? {
        guard source.identity === self.source.identity, part.sourceIdentity === self.source.identity, part.tapeIdentity === identity,
              events.indices.contains(part.frame) else { throw SPFailure.invalidOwnership }
        guard let range = part.visible else { return nil }
        guard let span = source.span(range.lowerBound, range.upperBound) else { throw SPFailure.invalidOwnership }
        return span
    }
    // Only a sealed native raw part may materialize the measured legacy
    // literal value. All projected fragments stay inside the protected
    // original body; the added delimiters/newlines are render data, not input.
    func liquidRawLiteral(part: SOFramePart, source: SPSourceBuffer,
                          budget: inout SPBudget) throws -> InlineString? {
        guard let fragments = part.liquidRawFragments else { return nil }
        guard source.identity === self.source.identity,
              part.sourceIdentity === source.identity, part.tapeIdentity === identity,
              events.indices.contains(part.frame), part.role == .raw, part.visible == nil,
              part.liquidNumericBoundary == nil else { throw SPFailure.invalidOwnership }
        let event = events[part.frame]
        guard event.role == .raw, event.protection == .raw, let parent = event.parent,
              events.indices.contains(parent), events[parent].role == .liquid else {
            throw SPFailure.invalidOwnership
        }
        var literal = "\n", previousEnd = event.body.lowerBound
        if fragments.isEmpty { try budget.step(.validation) }
        for fragment in fragments {
            let range: Range<Int>, prefix: String, suffix: String
            switch fragment {
            case .output(let operand): range = operand; prefix = "{{ "; suffix = " }}\n"
            case .tag(let markup): range = markup; prefix = "{% "; suffix = " %}\n"
            case .blank(let point): range = point; prefix = ""; suffix = "\n"
            }
            guard event.body.lowerBound <= range.lowerBound, range.upperBound <= event.body.upperBound,
                  previousEnd <= range.lowerBound, range.isEmpty == prefix.isEmpty,
                  let span = source.span(range.lowerBound, range.upperBound) else {
                throw SPFailure.invalidOwnership
            }
            previousEnd = range.upperBound
            // Preserve the single output fragment's exact historical charge.
            try budget.step(.validation, by: prefix.isEmpty ? 1 : 8)
            var remaining = range.count
            while remaining > 0 {
                let step = min(remaining, 256)
                try budget.step(.validation, by: step)
                remaining -= step
            }
            try Task.checkCancellation()
            literal.append(prefix)
            if !range.isEmpty { literal.append(source.value(span.range).string) }
            literal.append(suffix)
        }
        try Task.checkCancellation()
        return InlineString(literal)
    }

    // Only the assembly of this original ordered, nonexecutable part may
    // publish its typed rejection. No raw span or expression reader can
    // enter the part. The relative legacy line is presentation metadata.
    func liquidNumericDiagnostic(part: SOFramePart, source: SPSourceBuffer,
                                 budget: inout SPBudget) throws -> SONativeDiagnostic? {
        guard let boundary = part.liquidNumericBoundary else { return nil }
        guard source.identity === self.source.identity,
              part.sourceIdentity === source.identity, part.tapeIdentity === identity,
              events.indices.contains(part.frame), part.role == .statement, part.visible == nil,
              part.liquidRawFragments == nil else { throw SPFailure.invalidOwnership }
        let event = events[part.frame]
        guard event.role == .statement, event.protection == .inertTag, event.payload == nil,
              let parent = event.parent, events.indices.contains(parent), events[parent].role == .liquid,
              event.body.lowerBound <= boundary.token.lowerBound,
              boundary.token.upperBound <= event.body.upperBound,
              !boundary.token.isEmpty, boundary.token.count <= 9, boundary.legacyLine > 1,
              source.span(boundary.token.lowerBound, boundary.token.upperBound) != nil else {
            throw SPFailure.invalidOwnership
        }
        var value = 0
        for index in boundary.token {
            try budget.step(.validation)
            let byte = source.bytes[index]
            guard (48...57).contains(byte) else { throw SPFailure.invalidOwnership }
            value = value * 10 + Int(byte - 48)
        }
        guard Double(value) == boundary.value else { throw SPFailure.invalidOwnership }
        try Task.checkCancellation()
        return SONativeDiagnostic(sourceIdentity: source.identity.diagnosticIdentity,
            reason: .liquidLineUnexpectedNumber(value: boundary.value, originalOffset: boundary.token.lowerBound,
                                                 legacyLine: boundary.legacyLine))
    }

    func coordinates(at offset: Int, source: SPSourceBuffer) throws -> (line: Int, column: Int) {
        guard source.identity === self.source.identity, source.span(offset, offset) != nil else {
            throw SPFailure.invalidOwnership
        }
        return (source.line(at: offset), source.column(at: offset))
    }

}
