// SPDX-License-Identifier: Apache-2.0
// Source-owned grammar over the body of a validated executable frame.

import Foundation

// Rejection-only token evidence. The point identifies the original source
// and is validated against the complete owned output before presentation.
// A variableEnd point is the end of the payload, not a synthetic delimiter.
struct SPExpectedOutputToken: Error {
    let expected: TokenType
    let got: TokenType
    let point: SPSourceIndex
}

// Terminal rejection evidence issued only by the complete native output
// reader after reaching the existing recovery transition. The raw close
// is a diagnostic extent, never an executable frame or synthetic source.
struct SPRawOutputRejection: Error {
    enum Reason {
        case pairedBrace(rawClose: Int)
        case dashPipeTail(delimiter: UInt8, pipe: Int)
    }
    let point: SPSourceIndex
    let reason: Reason
}

struct SPExpressionReader {
    private var cursor: SPBoundedCursor
    private let mode: LiquidSyntaxMode
    private let extensionProfile: LiquidExtensionProfile
    private let depthLimit: Int
    private let plainOutputEnd: Bool
    private let terminalStrayQuote: Int?
    private let conditionalLeadingDash: Int?
    private let conditionalPairedJunkEnd: Int?
    private let ownedLexicalDiagnostics: Bool
    private let ownedOutputDiagnostics: Bool
    // Separate grammar authority from diagnostic presentation policy.
    // Only the native tape's complete output owner grants this capability.
    private let nativeOutputGrammar: Bool
    private let nativeOwnedGrammar: Bool
    private(set) var budget: SPBudget
    private var parsingCondition = false
    private var parsingHeaderOperand = false
    private var partialAttributeJunk = false

    init(source: SPSourceBuffer, span: SPSourceSpan, mode: LiquidSyntaxMode,
         extensionProfile: LiquidExtensionProfile = .standard,
         depthLimit: Int, budget: SPBudget, plainOutputEnd: Bool = false,
         terminalStrayQuote: Int? = nil, ownedLexicalDiagnostics: Bool = false,
         ownedOutputDiagnostics: Bool = false, nativeOutputGrammar: Bool = false,
         nativeOwnedGrammar: Bool = false, conditionalLeadingDash: Int? = nil,
         conditionalPairedJunkEnd: Int? = nil) throws {
        cursor = try source.cursor(in: span)
        self.mode = mode
        self.extensionProfile = extensionProfile
        self.depthLimit = depthLimit
        self.plainOutputEnd = plainOutputEnd
        self.terminalStrayQuote = terminalStrayQuote
        self.conditionalLeadingDash = conditionalLeadingDash
        self.conditionalPairedJunkEnd = conditionalPairedJunkEnd
        self.ownedLexicalDiagnostics = ownedLexicalDiagnostics
        self.ownedOutputDiagnostics = ownedOutputDiagnostics
        self.nativeOutputGrammar = nativeOutputGrammar
        self.nativeOwnedGrammar = nativeOwnedGrammar
        self.budget = budget
    }

    private struct Term {
        let expression: LiquidExpression
        let depth: Int
        // A reviewed digit-leading output root or terminal bare-bracket
        // primary may carry a witness. Only the complete expression entry
        // may discharge it; ordinary child primaries do not publish one.
        let recovery: SPRecovery?

        init(_ expression: LiquidExpression, depth: Int = 1, recovery: SPRecovery? = nil) {
            self.expression = expression
            self.depth = depth
            self.recovery = recovery
        }
    }

    // Header grammar consumes the same bounded cursor and primary machine as
    // output expressions. A successful operand returns its original owned
    // extent (including consumed trailing whitespace); delimiters stay unread.
    var headerOffset: Int { cursor.offset }

    mutating func headerPeek() throws -> UInt8? {
        try skipHeaderTrivia()
        return cursor.current
    }

    mutating func headerConsume(_ delimiter: UInt8) throws -> Bool {
        guard try headerPeek() == delimiter else { return false }
        try advance()
        return true
    }

    // Bounded tag-context lookahead. No token array and no cursor rewind.
    // Charge inspection as well as later consumption.
    private mutating func headerWord(at start: Int) throws -> InlineString? {
        guard let index = try headerWordEnd(at: start) else { return nil }
        return cursor.source.value(start..<index)
    }

    // The extent of headerWord(at:), with the same charges, without
    // materializing the spelling.
    private mutating func headerWordEnd(at start: Int) throws -> Int? {
        let end = cursor.span.end.offset
        guard start >= cursor.offset, start < end else { return nil }
        let bytes = cursor.source.bytes
        try budget.step(.expression)
        guard identifierStart(bytes[start]) else { return nil }
        var index = start + 1
        while index < end {
            try budget.step(.expression)
            let byte = bytes[index]
            if byte == 45 {
                guard index + 1 < end else { break }
                try budget.step(.expression)
                guard identifierStart(bytes[index + 1]) else { break }
            } else if !identifierStart(byte) && !isDigit(byte) {
                break
            }
            index += 1
        }
        if index < end && bytes[index] == 63 { index += 1 }
        return index
    }

    mutating func headerConsumeWord(_ word: StaticString) throws -> Bool {
        _ = try headerPeek()
        let start = cursor.offset
        guard let end = try headerWordEnd(at: start) else { return false }
        let bytes = cursor.source.bytes
        let matches = word.withUTF8Buffer { literal in
            literal.count == end - start && literal.elementsEqual(bytes[start..<end])
        }
        guard matches else { return false }
        _ = try identifier(header: true)
        return true
    }

    mutating func headerAttributeName() throws -> InlineString? {
        _ = try headerPeek()
        guard let name = try headerWord(at: cursor.offset), Self.headerKeyword(name.string) == nil else { return nil }
        return name
    }

    mutating func headerUnexpected() throws -> Never {
        _ = try headerPeek()
        let offset = cursor.offset
        let lexeme = try headerBoundaryLexeme()
        throw SPFailure.syntax("Unexpected token: \(lexeme.display)", offset)
    }

    mutating func headerDiscardLexeme() throws {
        guard try headerPeek() != nil else { throw SPFailure.invalidOwnership }
        _ = try headerBoundaryLexeme()
    }

    mutating func headerDiscardRemainder() throws {
        guard mode != .strict2 else { throw SPFailure.invalidOwnership }
        var previousEndsValue = true
        while try headerPeek() != nil {
            let lexeme = try headerBoundaryLexeme(afterValue: previousEndsValue)
            previousEndsValue = lexeme.endsValue
        }
    }

    // Collection/case headers stop at their first non-filter token. Strict2
    // normally takes one primary; the existing include-for grammar explicitly
    // admits a filter pipeline in all modes.
    mutating func headerExpression(allowStrict2Filters: Bool = false) throws -> (expression: LiquidExpression, consumed: SPSourceSpan) {
        let base = try headerOperand()
        guard mode != .strict2 || allowStrict2Filters else { return base }
        parsingHeaderOperand = true
        defer { parsingHeaderOperand = false }
        var filters: [Filter] = []
        while try headerConsume(124) {
            if mode == .lax {
                while try headerConsume(124) {}
                if try headerPeek() == nil { break }
            }
            guard let byte = try headerPeek(), identifierStart(byte) else { try headerUnexpected() }
            let name = try filterName()
            var positional: [LiquidExpression] = []
            var named: [NamedFilterArgument] = []
            if try headerConsume(58) {
                try skipSpace()
                try filterArguments(positional: &positional, named: &named)
            }
            try budget.step(.expression)
            filters.append(Filter(name: name, arguments: positional, namedArguments: named))
        }
        guard !filters.isEmpty else { return base }
        try budget.step(.expression)
        guard let consumed = cursor.source.span(base.consumed.start.offset, cursor.offset),
              cursor.span.contains(consumed) else { throw SPFailure.invalidOwnership }
        return (.filtered(expr: base.expression, filters: filters), consumed)
    }

    // Case/when alone retain the historical compact root=property and
    // root=>property lookup. No whitespace, no ==, no search for a property.
    mutating func headerCaseOperand() throws -> LiquidExpression {
        let result = try headerExpression()
        guard mode != .strict2, case .variable(let root) = result.expression,
              cursor.current == 61,
              cursor.offset - result.consumed.start.offset == root.utf8Count else { return result.expression }
        let end = cursor.span.end.offset
        let next = cursor.offset + 1
        guard next < end else { return result.expression }
        try budget.step(.expression)
        let propertyStart = cursor.source.bytes[next] == 62 ? next + 1 : next
        guard let property = try headerWord(at: propertyStart), Self.headerKeyword(property.string) == nil else {
            return result.expression
        }
        try advance()
        if cursor.offset < propertyStart { try advance() }
        let admitted = try identifier(header: true)
        guard admitted == property else { throw SPFailure.invalidOwnership }
        return try access(Term(result.expression), key: make(.literal(.string(admitted))), command: true, limit: depthLimit).expression
    }

    // The pinned tag lexer ignores standalone ! and ~ only in lax
    // include/render markup after its first string/identifier token. Enable
    // this policy on this one header reader, not on the document or other
    // expression/condition readers. Initial punctuation and != stay visible.
    mutating func headerPartialReference() throws -> (expression: LiquidExpression, consumed: SPSourceSpan) {
        let first = try headerPeek()
        if mode == .lax, let first {
            if first == 39 || first == 34 {
                partialAttributeJunk = true
            } else if identifierStart(first),
                      let name = try headerWord(at: cursor.offset),
                      Self.headerKeyword(name.string) == nil {
                partialAttributeJunk = true
            }
        }
        return try headerOperand()
    }

    mutating func headerIdentifier(allowEmpty: Bool = false) throws -> InlineString {
        let start = try headerPeek()
        let offset = cursor.offset
        if start == nil && allowEmpty { return InlineString("") }
        guard let start, identifierStart(start) else {
            let lexeme = try headerBoundaryLexeme()
            if mode == .strict2, let kind = lexeme.kind, ["number", "string", "end_of_string"].contains(kind) {
                throw SPFailure.syntax("Expected id but found \(kind)", offset)
            }
            throw SPFailure.syntax("Unexpected token: \(lexeme.display)", offset)
        }
        let name = try identifier(header: true)
        if let keyword = Self.headerKeyword(name.string) {
            throw SPFailure.syntax("Unexpected token: \(keyword)", offset)
        }
        return name
    }

    // Capture has a distinct target grammar. The retained lax/strict parser
    // accepts a first word-like run from a quoted name and numeric names
    // truncated toward zero; strict2 requires an identifier.
    mutating func headerCaptureTarget() throws -> InlineString {
        guard mode != .strict2, let first = try headerPeek() else {
            return try headerIdentifier()
        }
        let start = cursor.offset
        if first == 39 || first == 34 {
            let term = try quoted(delimiter: first)
            guard case .literal(.string(let value)) = term.expression else {
                throw SPFailure.invalidOwnership
            }
            // Keep the existing capture-name regex semantics, with a bounded
            // work charge over the admitted literal and cancellation checks.
            var remaining = value.utf8Count
            while remaining > 0 {
                let amount = min(remaining, 256)
                try budget.step(.expression, by: amount)
                remaining -= amount
            }
            try Task.checkCancellation()
            let spelling = value.string
            let match = spelling.range(of: #"[\w.\[\]-]+"#, options: .regularExpression)
            try Task.checkCancellation()
            guard let match else {
                throw SPFailure.syntax("Unexpected token: string(\(value))", start)
            }
            return InlineString(String(spelling[match]))
        }
        let numeric = try isDigit(first) || (first == 45 && nextIsDigit())
        if numeric {
            let term = try number(headerFragment: true)
            let value: Double
            switch term.expression {
            case .literal(.integer(let integer)): value = Double(integer)
            case .literal(.number(let number, _)): value = number
            default: throw SPFailure.invalidOwnership
            }
            // Preserve the retained truncation and Double spelling within its
            // safe domain. Outside it, reject at the owned numeric target
            // instead of trapping in Int(Double) or publishing a different name.
            guard let name = Int(exactly: value.rounded(.towardZero)) else {
                throw SPFailure.syntax("Numeric capture target outside safe Int conversion domain", start)
            }
            return InlineString(String(name))
        }
        return try headerIdentifier()
    }

    mutating func requireHeaderEnd() throws {
        guard try headerPeek() != nil else { return }
        let offset = cursor.offset
        let lexeme = try headerBoundaryLexeme()
        if mode == .strict2, let kind = lexeme.kind {
            throw SPFailure.syntax("Expected end_of_string but found \(kind)", offset)
        }
        throw SPFailure.syntax("Unexpected token: \(lexeme.display)", offset)
    }

    mutating func headerOperand(cycleDotLookup: Bool = false) throws -> (expression: LiquidExpression, consumed: SPSourceSpan) {
        try Task.checkCancellation()
        let first = try headerPeek()
        let start = cursor.offset
        guard let first else {
            throw SPFailure.syntax(mode == .strict2 ? "[:end_of_string] is not a valid expression" : "Unexpected token: %}", start)
        }
        parsingHeaderOperand = true
        defer { parsingHeaderOperand = false }
        let value: LiquidExpression
        if cycleDotLookup, mode != .strict2, first == 46, try nextIsDigit() {
            // The retained cycle contract interprets .05 as a lookup of the
            // exact key "05", not a decimal or normalized integer spelling.
            try advance()
            let digitsStart = cursor.offset
            let term = try number(headerFragment: true)
            guard case .literal(.integer) = term.expression else {
                throw SPFailure.syntax("Unexpected token: .", start)
            }
            let name = cursor.source.value(digitsStart..<cursor.offset)
            value = try make(.variable(name)).expression
        } else if try isDigit(first) || (first == 45 && nextIsDigit()) {
            // Header numeric tokens preserve the existing tag parser's
            // terminal decimal and lax adjacent-dot fragment behavior.
            let initial = try number(headerFragment: true)
            try skipSpace()
            if cursor.current == 46, try following() == 46 {
                try advance()
                try advance()
                try skipSpace()
                guard depthLimit > 1 else { throw LiquidError.limitExceeded("nestingDepth") }
                guard let next = cursor.current,
                      try isDigit(next) || (next == 45 && nextIsDigit()) else {
                    throw SPFailure.syntax("Expected numeric range endpoint", cursor.offset)
                }
                let end = try number(headerFragment: true)
                value = try make(.range(start: initial.expression, end: end.expression)).expression
            } else {
                value = initial.expression
            }
        } else if identifierStart(first) || first == 39 || first == 34 || first == 40 || first == 91 {
            value = try primary(remaining: depthLimit).expression
            // The retained named-primary parser rejects a call after an
            // ordinary root/dotted path in lax and strict. A bracket chain
            // is not a dotted-prefix call, and reserved tag-word roots have
            // a separate retained primary rule. Never turn a prohibited
            // call into an ignored cycle fragment.
            if mode != .strict2, cursor.current == 40 {
                var prefix = value
                while case .access(let base, _, let command) = prefix, command {
                    try budget.step(.validation)
                    prefix = base
                }
                if case .variable(let name) = prefix,
                   Self.headerKeyword(name.string) == nil || name.equals("empty") {
                    throw SPFailure.syntax("Expression is outside standard Liquid", cursor.offset)
                }
            }
        } else {
            let lexeme = try headerBoundaryLexeme()
            if mode == .strict2, let kind = lexeme.kind,
               ["comma", "close_round", "close_square", "colon", "dot", "dotdot", "pipe", "comparison", "dash", "question"].contains(kind) {
                throw SPFailure.syntax("[:\(kind), \"\(lexeme.display)\"] is not a valid expression", start)
            }
            throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
        }
        try skipSpace()
        guard cursor.offset > start,
              let consumed = cursor.source.span(start, cursor.offset), cursor.span.contains(consumed) else {
            throw SPFailure.invalidOwnership
        }
        return (value, consumed)
    }

    // Only the already-admitted lax/strict cycle fragment policy uses this.
    // Quotes are consumed as single lexical units, so a comma inside ignored
    // quoted text cannot become an item separator. No suffix AST is published.
    // Reject lexical errors; never silently swallow arbitrary source bytes.
    mutating func discardCycleFragmentSuffix() throws {
        guard mode != .strict2 else { throw SPFailure.invalidOwnership }
        var previousEndsValue = true
        while let byte = try headerPeek(), byte != 44 {
            let lexeme = try headerBoundaryLexeme(afterValue: previousEndsValue)
            previousEndsValue = lexeme.endsValue
        }
    }

    private mutating func skipHeaderTrivia() throws {
        try skipSpace()
        // The retained tag lexer ignores a hash suffix to LF in lax/strict.
        // Strict2 markup does not grant this permission.
        while mode != .strict2 && cursor.current == 35 {
            while let byte = cursor.current, byte != 10 { try advance() }
            try skipSpace()
        }
    }

    // Header identifiers follow the production tag-context keyword policy.
    // These are ASCII spellings, not a second token stream or a tag registry.
    // Shared tag/header token spelling classification; no source or grammar
    // authority is granted by this pure function.
    static func headerKeyword(_ spelling: String) -> String? {
        SOFilterNameGrammar.headerKeyword(spelling)
    }

    // A one-lexeme boundary observation is used only for local header error
    // presentation and lexically valid inert cycle suffixes. It shares the
    // reader's cursor, identifier/literal readers and budget; it does not
    // tokenize a document, choose grammar, or return executable nodes.
    private struct HeaderBoundaryLexeme {
        let kind: String?
        let display: String
        var endsValue = false
    }

    private mutating func headerBoundaryLexeme(afterValue: Bool = false, outputToken: Bool = false) throws -> HeaderBoundaryLexeme {
        guard let byte = try headerPeek() else {
            return .init(kind: "end_of_string", display: outputToken ? "}}" : "%}")
        }
        let start = cursor.offset
        if identifierStart(byte) {
            let name = try identifier(header: !outputToken)
            if !outputToken, let keyword = Self.headerKeyword(name.string) {
                return .init(kind: keyword == "contains" ? "comparison" : nil, display: keyword)
            }
            return .init(kind: "id", display: "identifier(\(name))", endsValue: true)
        }
        if byte == 39 || byte == 34 {
            let term = try quoted(delimiter: byte)
            guard case .literal(.string(let value)) = term.expression else { throw SPFailure.invalidOwnership }
            return .init(kind: "string", display: "string(\(value))", endsValue: true)
        }
        if try isDigit(byte) || (byte == 45 && !afterValue && nextIsDigit()) {
            let term = try number(headerFragment: !outputToken)
            let value: Double
            switch term.expression {
            case .literal(.integer(let number)): value = Double(number)
            case .literal(.number(let number, _)): value = number
            default: throw SPFailure.invalidOwnership
            }
            return .init(kind: "number", display: "number(\(value))", endsValue: true)
        }
        let kind: String?
        let display: String
        switch byte {
        case 44: kind = "comma"; display = ","
        case 58: kind = "colon"; display = ":"
        case 124: kind = "pipe"; display = "|"
        case 40: kind = "open_round"; display = "("
        case 41: kind = "close_round"; display = ")"
        case 91: kind = "open_square"; display = "["
        case 93: kind = "close_square"; display = "]"
        case 46:
            if try following() == 46 {
                try advance(); kind = "dotdot"; display = ".."
            } else { kind = "dot"; display = "." }
        case 61:
            if try following() == 61 { try advance(); kind = "comparison" }
            else { kind = nil }
            display = "=="
        case 33:
            guard try following() == 61 else { throw SPFailure.syntax("Unexpected character !", start) }
            try advance(); kind = "comparison"; display = "!="
        case 60, 62:
            let next = try following()
            if next == 61 {
                try advance(); display = byte == 60 ? "<=" : ">="
            } else if byte == 60 && next == 62 {
                try advance(); display = "!="
            } else { display = byte == 60 ? "<" : ">" }
            kind = "comparison"
        case 45 where mode == .strict2: kind = "dash"; display = "-"
        case 63 where mode == .strict2: kind = "question"; display = "?"
        default:
            throw SPFailure.syntax("Unexpected character \(String(decoding: [byte], as: UTF8.self))", start)
        }
        try advance()
        return .init(kind: kind, display: display, endsValue: byte == 41 || byte == 93)
    }

    // Select a policy directly. No strict-first retry or refund of consumed work.
    mutating func expression(allowEmpty: Bool = false, assignmentRHS: Bool = false,
                             checkpoint: (@Sendable (String, Int) -> Void)? = nil) throws -> SPExpressionOutcome {
        do {
            if let quote = terminalStrayQuote {
                guard allowEmpty, !assignmentRHS, plainOutputEnd || nativeOutputGrammar,
                      mode == .lax || ownedOutputDiagnostics else {
                    throw SPFailure.syntax("Unclosed owned frame", quote)
                }
                // A conditional final-output boundary never authorizes a strict AST.
                // Let the owned prefix reach a known earlier lexical error
                // (e.g. filter-name dollar) before projecting this quote.
            }
            var terminalQuoteDischarged = terminalStrayQuote == nil
            let outcome = try expressionBody(allowEmpty: allowEmpty, assignmentRHS: assignmentRHS,
                                             lax: mode == .lax, checkpoint: checkpoint)
            if case .recovered(_, let witnesses) = outcome {
                guard !witnesses.isEmpty else { throw SPFailure.invalidOwnership }
                var previousEnd = cursor.span.start.offset
                for witness in witnesses {
                    try budget.step(.validation)
                    guard cursor.span.contains(witness.span),
                          witness.span.start.offset >= previousEnd,
                          witness.span.start.offset < witness.span.end.offset else {
                        throw SPFailure.invalidOwnership
                    }
                    previousEnd = witness.span.end.offset
                    if conditionalLeadingDash == nil, let quote = terminalStrayQuote,
                       witness.span.start.offset == quote, witness.span.end.offset == quote + 1,
                       (witness.diagnostic == "Ignored terminal lax filter stray quote" ||
                        (nativeOutputGrammar && witness.diagnostic == "Ignored lax filter stray quote before filter")) {
                        terminalQuoteDischarged = true
                    }
                    if let end = conditionalPairedJunkEnd, let quote = terminalStrayQuote,
                       nativeOutputGrammar, mode == .lax,
                       witness.diagnostic == "Ignored paired lax filter quote fragment",
                       witness.span.start.offset == quote, witness.span.end.offset == end {
                        terminalQuoteDischarged = true
                    }
                    if let dash = conditionalLeadingDash, let quote = terminalStrayQuote,
                       nativeOutputGrammar, mode == .lax, witnesses.count == 1,
                       witness.diagnostic == "Interpreted leading lax dash root",
                       witness.span.start.offset == dash,
                       witness.span.range.contains(quote),
                       witness.span.end.offset == cursor.span.end.offset {
                        terminalQuoteDischarged = true
                    }
                }
            }
            if let quote = terminalStrayQuote, !terminalQuoteDischarged || mode != .lax {
                if ownedOutputDiagnostics { try rejectTerminalOutputQuote(at: quote) }
                throw SPFailure.syntax("Unclosed owned frame", quote)
            }
            return outcome
        } catch let failure as SPFailure {
            // The known unterminated token dominates a local parser-token
            // refusal, not an earlier typed lexical or operational failure.
            if ownedOutputDiagnostics, allowEmpty, !assignmentRHS, let quote = terminalStrayQuote {
                switch failure {
                case .invalidOwnership: break
                case .syntax, .unsupported: try rejectTerminalOutputQuote(at: quote)
                }
            }
            return .rejected(failure)
        }
    }

    private mutating func rejectTerminalOutputQuote(at offset: Int) throws -> Never {
        guard cursor.span.range.contains(offset) else { throw SPFailure.invalidOwnership }
        let byte = cursor.source.bytes[offset]
        guard byte == 34 || byte == 39 else { throw SPFailure.invalidOwnership }
        if mode == .strict2 { try rejectOwnedLexical(byte, at: offset) }
        try budget.step(.expression)
        try Task.checkCancellation()
        throw LexerError.unterminatedString(position: offset)
    }

    private mutating func expressionBody(allowEmpty: Bool, assignmentRHS: Bool, lax: Bool,
                                          checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPExpressionOutcome {
        try skipSpace()
        if allowEmpty, cursor.current == nil {
            return try .success(make(.literal(.null)).expression)
        }
        // These owned primary tokens are rejected in every mode in which
        // they reach this transition. Preserve the existing lax dash route
        // and all signed numeric literals. Full lexical precedence remains
        // a separate obligation; this does not scan other source frames.
        if cursor.current == 124 {
            try rejectExpressionPrimary(kind: "pipe", spelling: "|")
        }
        if nativeOwnedGrammar, assignmentRHS, mode == .strict2,
           cursor.current == 61, try following() != 61, try onlyWhitespace(from: cursor.offset + 1) {
            throw SPFailure.syntax("Unexpected character =", cursor.offset)
        }
        if ownedLexicalDiagnostics, cursor.current == 33, try following() != 61 {
            try rejectOwnedLexical(33, at: cursor.offset)
        }
        if mode == .strict2, cursor.current == 45, !(try nextIsDigit()) {
            if nativeOutputGrammar, ownedOutputDiagnostics, terminalStrayQuote == nil,
               let dollar = try rejectedDashFilterDollar() {
                try rejectOwnedLexical(36, at: dollar)
            }
            try rejectExpressionPrimary(kind: "dash", spelling: "-")
        }
        // A nonnumeric leading dash is lexical failure in strict output
        // and in the reviewed outer assignment/echo contexts. Do not steal
        // the successful lax output leading-dash recovery.
        if ownedLexicalDiagnostics, mode != .strict2, (!lax || !allowEmpty),
           cursor.current == 45, !(try nextIsDigit()) {
            try rejectOwnedLexical(45, at: cursor.offset)
        }
        let base: LiquidExpression
        var pendingRecoveries: [SPRecovery] = []
        var quotedGrouping = false
        if nativeOwnedGrammar, lax, cursor.current == 40,
           let grouping = try laxQuotedGroupPrefix() {
            quotedGrouping = true
            pendingRecoveries.append(grouping)
            base = try make(.literal(.null)).expression
            if cursor.current == 41 { try advance(); try skipSpace() }
        } else if lax, allowEmpty, let byte = cursor.current, isDigit(byte),
           let root = try laxDigitLeadingRoot(checkpoint: checkpoint) {
            guard let witness = root.recovery else { throw SPFailure.invalidOwnership }
            if !nativeOutputGrammar { return .recovered(root.expression, [witness]) }
            base = root.expression
            pendingRecoveries.append(witness)
        } else if lax, allowEmpty, cursor.current == 45,
           let next = try following(), isASCIISpace(next) {
            pendingRecoveries.append(try leadingDashPrefix(checkpoint: checkpoint))
            base = try make(.variable(InlineString("-"))).expression
        } else if lax, allowEmpty, cursor.current == 91 {
            let term = try primaryMachine(.start(remaining: depthLimit, rangeEndpoint: false),
                                          terminalBareBracketStart: cursor.offset)
            if let recovery = term.recovery {
                return .recovered(term.expression, [recovery])
            }
            base = term.expression
        } else {
            base = try primary(remaining: depthLimit).expression
        }
        var filters: [Filter] = []
        while let byte = cursor.current {
            if nativeOwnedGrammar, !allowEmpty, mode != .strict2, byte == 35 {
                try skipHeaderTrivia()
                continue
            }
            if byte != 124 {
                // The native leading-dash root may independently carry
                // the one reviewed terminal filtered ')' witness. Other
                // recovery/suffix combinations remain explicit refusals.
                let composedDashClose = nativeOutputGrammar && lax && allowEmpty &&
                    pendingRecoveries.count == 1 &&
                    pendingRecoveries.first?.diagnostic == "Interpreted leading lax dash root" &&
                    !filters.isEmpty && byte == 41
                if nativeOutputGrammar, lax, allowEmpty, filters.isEmpty,
                   pendingRecoveries.count == 1,
                   pendingRecoveries.first?.diagnostic == "Interpreted digit-leading lax root",
                   precededBySpace(), try terminalIdentifier() {
                    let suffix = try recoverTerminalValueSuffix(base, assignment: false, checkpoint: checkpoint)
                    guard case .recovered(let value, let witnesses) = suffix else { throw SPFailure.invalidOwnership }
                    return .recovered(value, pendingRecoveries + witnesses)
                }
                if let recovery = pendingRecoveries.first, !composedDashClose {
                    let reason = recovery.diagnostic == "Interpreted leading lax dash root"
                        ? "combined leading dash and suffix recovery"
                        : "combined lexical and suffix recovery"
                    throw SPFailure.unsupported(reason, cursor.offset)
                }
                if lax, allowEmpty, !filters.isEmpty, byte == 41 {
                    let start = cursor.offset
                    try advance()
                    try skipRecoveryWhitespace()
                    guard cursor.current == nil else {
                        throw SPFailure.syntax("Unexpected token: )", start)
                    }
                    guard let span = cursor.source.span(start, cursor.offset),
                          cursor.span.contains(span) else { throw SPFailure.invalidOwnership }
                    try Task.checkCancellation()
                    try budget.step(.validation)
                    try budget.step(.expression)
                    return .recovered(.filtered(expr: base, filters: filters),
                                      pendingRecoveries + [SPRecovery(diagnostic: "Ignored terminal filtered closing parenthesis", span: span)])
                }
                if !filters.isEmpty, byte == 41 {
                    try budget.step(.expression)
                    let reason = mode == .strict2
                        ? "Expected end_of_string but found close_round"
                        : "Unexpected token: )"
                    throw SPFailure.syntax(reason, cursor.offset)
                }
                // An independent dollar token after the unfiltered base
                // has no filter-context or dot-lookup authority.
                if ownedLexicalDiagnostics, filters.isEmpty, byte == 36 {
                    try rejectOwnedLexical(byte, at: cursor.offset)
                }
                if lax, assignmentRHS, filters.isEmpty, precededBySpace() {
                    return try recoverTerminalValueSuffix(base, assignment: true, checkpoint: checkpoint)
                }
                if lax, allowEmpty, filters.isEmpty, byte == 33, precededBySpace() {
                    return try recoverExclamation(base, checkpoint: checkpoint)
                }
                // The public named-primary boundary rejects calls in lax
                // and strict, including terminal empty calls. Preserve the
                // location-free projection for a lexically proved tail.
                if nativeOutputGrammar, ownedOutputDiagnostics, mode != .strict2,
                   allowEmpty, filters.isEmpty, byte == 40, terminalStrayQuote == nil,
                   case .variable = base, try simpleRejectedCallTail() {
                    try Task.checkCancellation()
                    try budget.step(.validation)
                    throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
                }
                if lax, allowEmpty, filters.isEmpty, byte == 40 {
                    if nativeOutputGrammar {
                        var root = base
                        while case .access(let value, _, let command) = root, command {
                            try budget.step(.validation); root = value
                        }
                        if case .variable = root {
                            throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
                        }
                    }
                    return try recoverEmptyCall(base, checkpoint: checkpoint)
                }
                if lax, allowEmpty,
                   let reason = try terminalLaxSuffixReason(byte, base: base, hasFilters: !filters.isEmpty) {
                    throw SPFailure.syntax(reason, cursor.offset)
                }
                if lax, allowEmpty, filters.isEmpty, precededBySpace(),
                   identifierStart(byte) || isDigit(byte) || [34, 39, 45, 60, 61, 62].contains(byte) {
                    return try recoverTerminalValueSuffix(base, assignment: false, checkpoint: checkpoint)
                }
                // This transition has already exhausted the applicable
                // recovery productions. It cannot admit another AST node.
                // Keep old experimental readers on their previous policy.
                if ownedOutputDiagnostics, allowEmpty, !lax, !filters.isEmpty,
                   byte == 34 || byte == 39 {
                    try rejectDollarAfterQuotedTail(delimiter: byte)
                }
                if ownedLexicalDiagnostics || assignmentRHS {
                    try classifyRejectedValueTail(byte, output: allowEmpty, assignment: assignmentRHS)
                }
                if !lax, let reason = try strictSuffixReason(byte) {
                    throw SPFailure.syntax(reason, cursor.offset)
                }
                if nativeOwnedGrammar {
                    let offset = cursor.offset
                    let lexeme = try headerBoundaryLexeme(afterValue: true, outputToken: allowEmpty)
                    if mode == .strict2, let kind = lexeme.kind {
                        throw SPFailure.syntax("Expected end_of_string but found \(kind)", offset)
                    }
                    throw SPFailure.syntax("Unexpected token: \(lexeme.display)", offset)
                }
                throw SPFailure.unsupported("expression suffix", cursor.offset)
            }
            try advance()
            try skipSpace()
            // Empty slots are an explicit lax filter-list grammar rule, as in
            // the retained headerExpression path; they are not filter calls.
            if lax {
                while cursor.current == 124 {
                    try advance()
                    try skipSpace()
                }
                if cursor.current == nil { break }
            } else if cursor.current == 124 || cursor.current == nil {
                // In the filter-name state a pipe is an unexpected token,
                // not an invalid primary. The owner selects the end token.
                try budget.step(.expression)
                let reason: String
                if cursor.current == 124 {
                    reason = "Unexpected token: |"
                } else if mode == .strict2 {
                    reason = "Expected id but found end_of_string"
                } else {
                    reason = allowEmpty ? "Unexpected token: }}" : "Unexpected token: %}"
                }
                throw SPFailure.syntax(reason, cursor.offset)
            }
            let name = try filterName()
            try skipSpace()
            // The immediately preceding token is a complete, admitted
            // filter identifier, not a numeric operand or a tag opener.
            // Classify its rejected dash/question suffix only within the
            // native complete output. Do not broaden a recovery permission.
            // Mixed recovery and conditional quote precedence stay with
            // their existing owner-specific paths.
            if nativeOutputGrammar, ownedOutputDiagnostics, allowEmpty,
               pendingRecoveries.isEmpty, terminalStrayQuote == nil {
                if cursor.current == 45 {
                    if mode != .strict2 {
                        try rejectOwnedLexical(45, at: cursor.offset)
                    }
                    if try nextIsDigit() {
                        try rejectOwnedLexical(45, at: cursor.offset)
                    }
                    try budget.step(.expression)
                    throw SPFailure.syntax("Expected end_of_string but found dash", cursor.offset)
                }
                if cursor.current == 63 {
                    if mode != .strict2 {
                        try rejectOwnedLexical(63, at: cursor.offset)
                    }
                    try budget.step(.expression)
                    throw SPFailure.syntax("Expected end_of_string but found question", cursor.offset)
                }
            }
            if cursor.current == 36 {
                if lax, allowEmpty {
                    guard nativeOutputGrammar || pendingRecoveries.first?.diagnostic != "Interpreted leading lax dash root" else {
                        throw SPFailure.unsupported("combined leading dash and lexical recovery", cursor.offset)
                    }
                    pendingRecoveries.append(try filterNameDollarJunk(checkpoint: checkpoint))
                } else if ownedLexicalDiagnostics {
                    try rejectOwnedLexical(36, at: cursor.offset)
                }
            }
            var arguments: [LiquidExpression] = []
            var namedArguments: [NamedFilterArgument] = []
            if cursor.current == 58 {
                try advance()
                try skipSpace()
                try filterArguments(positional: &arguments, named: &namedArguments,
                                    ownedExpressionDiagnostics: true)
                // The retained output filter lexer grants this permission
                // after a string token. Restrict this slice to a single
                // positional literal string (no comma/context transition).
                if lax, allowEmpty, arguments.count == 1, namedArguments.isEmpty,
                   case .literal(.string) = arguments[0],
                   let byte = cursor.current, byte == 34 || byte == 39 {
                    guard nativeOutputGrammar || pendingRecoveries.first?.diagnostic != "Interpreted leading lax dash root" else {
                        throw SPFailure.unsupported("combined leading dash and lexical recovery", cursor.offset)
                    }
                    let allowRawBraceRejection = pendingRecoveries.isEmpty
                    pendingRecoveries.append(try pairedFilterQuoteJunk(delimiter: byte,
                        allowRawBraceRejection: allowRawBraceRejection, checkpoint: checkpoint))
                }
            }
            try budget.step(.expression)
            filters.append(Filter(name: name, arguments: arguments, namedArguments: namedArguments))
            if quotedGrouping, cursor.current == 41 { try advance(); try skipSpace() }
        }
        let value: LiquidExpression
        if filters.isEmpty {
            value = base
        } else {
            try budget.step(.expression)
            value = .filtered(expr: base, filters: filters)
        }
        if !pendingRecoveries.isEmpty { return .recovered(value, pendingRecoveries) }
        return .success(value)
    }

    // A quoted scalar followed by a close or filter pipe is the pinned
    // lax nil-fragment production, not a new executable expression.
    private mutating func laxQuotedGroupPrefix() throws -> SPRecovery? {
        let start = cursor.offset
        var position = start + 1
        try rejectionSkipSpace(&position)
        guard let delimiter = try rejectionByte(at: position), delimiter == 34 || delimiter == 39 else { return nil }
        position += 1
        while let byte = try rejectionByte(at: position), byte != delimiter { position += 1 }
        guard try rejectionByte(at: position) == delimiter else { return nil }
        position += 1
        let end = position
        try rejectionSkipSpace(&position)
        guard let boundary = try rejectionByte(at: position), boundary == 41 || boundary == 124,
              let span = cursor.source.span(start, end), cursor.span.contains(span) else { return nil }
        while cursor.offset < position { try advance() }
        try Task.checkCancellation()
        try budget.step(.validation)
        return SPRecovery(diagnostic: "Ignored lax quoted grouping", span: span)
    }

    // The filter name was already parsed as an identifier. A run of '$'
    // bytes before a colon/pipe or a sealed plain output end is lexical junk,
    // not part of the name and never a lookup. Trim-marked ends remain distinct.
    // The end permission is minted by the tape; no out-of-owner byte inspection.
    private mutating func filterNameDollarJunk(checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPRecovery {
        let start = cursor.offset
        checkpoint?("filter-dollar-junk", start)
        try Task.checkCancellation()
        guard cursor.current == 36 else { throw SPFailure.invalidOwnership }
        while cursor.current == 36 { try advance() }
        let end = cursor.offset
        try skipRecoveryWhitespace()
        if let boundary = cursor.current {
            guard boundary == 58 || boundary == 124 else {
                try rejectOwnedLexical(36, at: start)
            }
        } else {
            guard plainOutputEnd else {
                try rejectOwnedLexical(36, at: start)
            }
        }
        guard let span = cursor.source.span(start, end), cursor.span.contains(span) else {
            throw SPFailure.invalidOwnership
        }
        try Task.checkCancellation()
        try budget.step(.validation)
        return SPRecovery(diagnostic: "Ignored lax filter name dollar junk", span: span)
    }

    // A matched fragment is wholly owned. The separate EOF candidate can
    // discharge only the original terminal stray quote after the already
    // parsed single positional literal string. Never invent a closing quote.
    private mutating func pairedFilterQuoteJunk(delimiter: UInt8, allowRawBraceRejection: Bool,
                                               checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPRecovery {
        let start = cursor.offset
        checkpoint?("filter-quote-junk", start)
        try Task.checkCancellation()
        guard cursor.current == delimiter else { throw SPFailure.invalidOwnership }
        try advance()
        let quoteEnd = cursor.offset
        try skipRecoveryWhitespace()
        if terminalStrayQuote == start, let end = conditionalPairedJunkEnd {
            guard nativeOutputGrammar, mode == .lax, cursor.current == 124,
                  end > cursor.offset, end <= cursor.span.end.offset,
                  cursor.source.bytes[end - 1] == delimiter,
                  let span = cursor.source.span(start, end), cursor.span.contains(span) else {
                throw SPFailure.invalidOwnership
            }
            while cursor.offset < end {
                guard let byte = cursor.current, byte != 123 && byte != 125 else {
                    throw SPFailure.invalidOwnership
                }
                try advance()
            }
            try skipRecoveryWhitespace()
            guard cursor.current == nil || cursor.current == 124 else { throw SPFailure.invalidOwnership }
            try Task.checkCancellation()
            try budget.step(.validation)
            return SPRecovery(diagnostic: "Ignored paired lax filter quote fragment", span: span)
        }
        if terminalStrayQuote == start {
            guard plainOutputEnd || nativeOutputGrammar,
                  cursor.current == nil || (nativeOutputGrammar && cursor.current == 124),
                  let span = cursor.source.span(start, quoteEnd), cursor.span.contains(span) else {
                throw SPFailure.invalidOwnership
            }
            try Task.checkCancellation()
            try budget.step(.validation)
            // The one-byte witness cannot consume or synthesize the pipe.
            // The ordinary filter loop owns every subsequent operand.
            let diagnostic = cursor.current == nil ? "Ignored terminal lax filter stray quote" :
                "Ignored lax filter stray quote before filter"
            return SPRecovery(diagnostic: diagnostic, span: span)
        }
        guard cursor.current == 124 else {
            // A complete, ordinary terminal quoted token is not the
            // approved quote-before-pipe recovery. Present it as the
            // rejected original token, without granting new authority.
            if nativeOutputGrammar, ownedOutputDiagnostics, terminalStrayQuote == nil,
               let spelling = try terminalSimpleQuotedSpelling(from: quoteEnd, delimiter: delimiter) {
                throw SPFailure.syntax("Unexpected token: string(\(spelling))", start)
            }
            throw SPFailure.unsupported("unapproved lax filter quote boundary", start)
        }
        let initialPipe = cursor.offset
        while let byte = cursor.current, byte != delimiter {
            // Do not grant new framing or profile authority to discarded
            // markup. These mixed cases require separate evidence.
            if byte == 123 || byte == 125 || (byte == 36 && !nativeOutputGrammar) {
                if byte == 123, allowRawBraceRejection, nativeOutputGrammar, ownedOutputDiagnostics,
                   terminalStrayQuote == nil,
                   let rawClose = try pairedBraceRawClose(after: initialPipe, delimiter: delimiter),
                   let point = cursor.source.span(cursor.offset, cursor.offset)?.start {
                    try Task.checkCancellation()
                    throw SPRawOutputRejection(point: point, reason: .pairedBrace(rawClose: rawClose))
                }
                throw SPFailure.unsupported("ambiguous lax filter quote fragment", cursor.offset)
            }
            try advance()
        }
        guard cursor.current == delimiter else {
            throw SPFailure.unsupported("unpaired lax filter quote fragment", start)
        }
        try advance()
        var end = cursor.offset
        try skipRecoveryWhitespace()
        // The retained lexer skips the bytes after the matched stray quote
        // until its next pipe/end. Admit only simple ASCII word-like junk
        // within this sealed owner. Dollar bytes are inert here, never
        // names or system properties. No quote, brace or operator admission.
        while let byte = cursor.current, byte != 124 {
            guard isASCIILetterOrUnderscore(byte) || isDigit(byte) || byte == 45 || byte == 36 ||
                    (nativeOutputGrammar && (byte == 43 || byte == 63)) || isASCIISpace(byte) else {
                throw SPFailure.unsupported("ambiguous lax filter quote trailing junk", cursor.offset)
            }
            try advance()
            if !isASCIISpace(byte) { end = cursor.offset }
        }
        guard let span = cursor.source.span(start, end), cursor.span.contains(span) else {
            throw SPFailure.invalidOwnership
        }
        try Task.checkCancellation()
        try budget.step(.validation)
        return SPRecovery(diagnostic: "Ignored paired lax filter quote fragment", span: span)
    }

    // Proof limited to a whitespace-separated "{{ ASCII_identifier }}"
    // inside the paired fragment, immediately followed by its quote. The
    // raw lexer reaches the opener because its quote search stops at the
    // first raw close. No child is parsed or admitted.
    private mutating func pairedBraceRawClose(after pipe: Int, delimiter: UInt8) throws -> Int? {
        let bytes = cursor.source.bytes, end = cursor.span.end.offset, brace = cursor.offset
        guard end - brace >= 6, bytes[brace + 1] == 123, pipe < brace else { return nil }
        for index in (pipe + 1)..<brace {
            try budget.step(.expression)
            guard isASCIISpace(bytes[index]) else { return nil }
        }
        var position = brace + 2
        while position < end && isASCIISpace(bytes[position]) {
            try budget.step(.expression); position += 1
        }
        guard position < end, isASCIILetterOrUnderscore(bytes[position]) else { return nil }
        while position < end {
            try budget.step(.expression)
            let byte = bytes[position]
            if byte == 46 {
                guard position + 1 < end, isASCIILetterOrUnderscore(bytes[position + 1]) else { return nil }
            } else if !isASCIILetterOrUnderscore(byte) && !isDigit(byte) { break }
            position += 1
        }
        while position < end && isASCIISpace(bytes[position]) {
            try budget.step(.expression); position += 1
        }
        guard end - position >= 3, bytes[position] == 125,
              bytes[position + 1] == 125, bytes[position + 2] == delimiter else { return nil }
        try budget.step(.validation)
        return position
    }

    // Preserve the reviewed leading '-' output root and its inert prefix up
    // to the first real pipe in this already sealed output payload. The
    // retained lexer scans raw bytes; quote/pipe or delimiter disagreements
    // are not authorized by this bounded slice. Never reframe the document.
    private mutating func leadingDashPrefix(checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPRecovery {
        let start = cursor.offset
        checkpoint?("leading-dash", start)
        try Task.checkCancellation()
        try advance() // The '-' itself is the admitted root name.
        var quote: UInt8?
        var quoteStart: Int?
        while let byte = cursor.current {
            // The retained lax dash scanner discards this prefix. A
            // dollar inside it never becomes a lookup or a profile grant.
            // Opening braces within a sealed quote are inert. Closing
            // braces and quoted pipes require their actual raw boundary.
            if byte == 123 || byte == 125 || (byte == 36 && !nativeOutputGrammar) {
                // An opening brace inside an already owned quote cannot
                // mint a new frame. Never cross an actual raw close.
                var inertBrace = false
                if nativeOutputGrammar, quote != nil, byte != 36 {
                    let next = try following()
                    try budget.step(.expression)
                    let previous = cursor.source.bytes[cursor.offset - 1]
                    inertBrace = byte == 123 || (next != 123 && next != 125 && next != 37 &&
                                 previous != 123 && previous != 125 && previous != 37)
                }
                guard inertBrace else {
                    throw SPFailure.unsupported("ambiguous leading dash prefix", cursor.offset)
                }
            }
            if byte == 124 {
                if let delimiter = quote {
                    // The retained dash prefix scanner ignores the opening
                    // quote and stops at this raw pipe. Prove only the
                    // simple identifier + unmatched closing quote at the
                    // physical source end. Other mixed tails stay open.
                    if nativeOutputGrammar, ownedLexicalDiagnostics, plainOutputEnd,
                       cursor.span.end.offset == cursor.source.bytes.count - 2,
                       let offset = try dashPipeUnterminatedQuote(delimiter: delimiter) {
                        try Task.checkCancellation()
                        throw LexerError.unterminatedString(position: offset)
                    }
                    if nativeOutputGrammar, ownedOutputDiagnostics, plainOutputEnd,
                       cursor.span.end.offset < cursor.source.bytes.count - 2,
                       let offset = try dashPipeUnterminatedQuote(delimiter: delimiter),
                       let point = cursor.source.span(offset, offset)?.start {
                        try Task.checkCancellation()
                        // The assembly owner, not the expression reader,
                        // must establish the later source tail is inert.
                        throw SPRawOutputRejection(point: point, reason: .dashPipeTail(delimiter: delimiter, pipe: cursor.offset))
                    }
                    throw SPFailure.unsupported("quoted pipe in leading dash prefix", cursor.offset)
                }
                break
            }
            if let active = quote {
                if byte == active { quote = nil; quoteStart = nil }
            } else if byte == 34 || byte == 39 {
                quote = byte
                quoteStart = cursor.offset
            }
            try advance()
        }
        let provenUnclosedDash = nativeOutputGrammar && conditionalLeadingDash == start &&
            terminalStrayQuote != nil && quoteStart == terminalStrayQuote &&
            cursor.offset == cursor.span.end.offset
        guard quote == nil || provenUnclosedDash, let span = cursor.source.span(start, cursor.offset),
              cursor.span.contains(span) else {
            throw SPFailure.unsupported("unclosed leading dash prefix", start)
        }
        checkpoint?("leading-dash-validation", cursor.offset)
        try Task.checkCancellation()
        try budget.step(.validation)
        return SPRecovery(diagnostic: "Interpreted leading lax dash root", span: span)
    }

    // Rejection-only proof for the bounded raw-dash/quoted-pipe case.
    // No executable token is emitted and the cursor never leaves its owner.
    private mutating func dashPipeUnterminatedQuote(delimiter: UInt8) throws -> Int? {
        let end = cursor.span.end.offset
        var position = cursor.offset + 1
        while position < end {
            try budget.step(.expression)
            if !isASCIISpace(cursor.source.bytes[position]) { break }
            position += 1
        }
        guard position < end, isASCIILetterOrUnderscore(cursor.source.bytes[position]) else { return nil }
        while position < end {
            try budget.step(.expression)
            let byte = cursor.source.bytes[position]
            if !isASCIILetterOrUnderscore(byte) && !isDigit(byte) { break }
            position += 1
        }
        while position < end {
            try budget.step(.expression)
            if !isASCIISpace(cursor.source.bytes[position]) { break }
            position += 1
        }
        guard position < end, cursor.source.bytes[position] == delimiter else { return nil }
        let offset = position
        position += 1
        while position < end {
            try budget.step(.expression)
            guard isASCIISpace(cursor.source.bytes[position]) else { return nil }
            position += 1
        }
        try budget.step(.validation)
        return offset
    }

    // A complete, unfiltered lax value may retain one whitespace-separated
    // terminal lexical unit under its explicit owner policy. Output and tag
    // tokens differ: output punctuation is one byte; assignment comparisons
    // use the retained tag lexeme policy. Echo and conditions gain no authority.
    private mutating func recoverTerminalValueSuffix(_ base: LiquidExpression, assignment: Bool,
                                                       checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPExpressionOutcome {
        let start = cursor.offset
        let owner = assignment ? "assignment" : "output"
        let refusal = "unapproved lax \(owner) suffix"
        checkpoint?("\(owner)-suffix", start)
        try Task.checkCancellation()
        guard let byte = cursor.current else { throw SPFailure.invalidOwnership }
        let standaloneBang = byte == 33 ? try following() != 61 : false
        if assignment, nativeOwnedGrammar, ownedLexicalDiagnostics,
           definitelyInvalidValueByte(byte), byte != 63 {
            try rejectOwnedLexical(byte, at: start)
        }
        if assignment, nativeOwnedGrammar, ownedLexicalDiagnostics, byte == 63,
           try simpleRejectionWordTail(from: start + 1) {
            try rejectOwnedLexical(byte, at: start)
        }
        var rejectedToken: String?
        var quotedRejectedToken: String?
        var numericRejectedToken: String?
        if !assignment && [45, 60, 61, 62].contains(byte) {
            // The retained output lexer admits a single punctuation byte.
            // In particular, ==, <= and >= are not a single lax output token.
            try advance()
        } else if byte == 33 || byte == 45 {
            // The retained assignment lexer admits standalone !/- only on
            // the line of the preceding value.
            var probe = start
            while probe > cursor.span.start.offset {
                try budget.step(.expression)
                let previous = cursor.source.bytes[probe - 1]
                if !isASCIISpace(previous) { break }
                guard previous != 10 else {
                    if assignment, nativeOwnedGrammar, ownedLexicalDiagnostics,
                       try simpleRejectionWordTail(from: start + 1) {
                        try rejectOwnedLexical(byte, at: start)
                    }
                    throw SPFailure.unsupported(refusal, start)
                }
                probe -= 1
            }
            try advance()
        } else if byte == 61 || byte == 60 || byte == 62 {
            let lexeme = try headerBoundaryLexeme(afterValue: true)
            guard ["==", "<", ">"].contains(lexeme.display) else {
                if assignment, nativeOwnedGrammar, try simpleRejectionWordTail(from: cursor.offset) {
                    throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
                }
                throw SPFailure.unsupported(refusal, start)
            }
        } else if identifierStart(byte) || isDigit(byte) || byte == 39 || byte == 34 {
            let numericOutputSuffix = nativeOutputGrammar && !assignment && isDigit(byte)
            let lexeme = try headerBoundaryLexeme(afterValue: true, outputToken: !assignment && !numericOutputSuffix)
            guard let kind = lexeme.kind, ["id", "number", "string"].contains(kind) else {
                if assignment, nativeOwnedGrammar, identifierStart(byte),
                   try simpleRejectionWordTail(from: cursor.offset) {
                    throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
                }
                throw SPFailure.unsupported(refusal, start)
            }
            if kind == "id" { rejectedToken = lexeme.display }
            if nativeOutputGrammar, !assignment, kind == "string" { quotedRejectedToken = lexeme.display }
            if numericOutputSuffix && kind == "number" { numericRejectedToken = lexeme.display }
        } else {
            throw SPFailure.unsupported(refusal, start)
        }
        try skipRecoveryWhitespace()
        guard cursor.current == nil else {
            checkpoint?("\(owner)-rejection", cursor.offset)
            try Task.checkCancellation()
            // The one-token lax production failed. Its first token
            // remains the diagnostic subject, not a later executable tail.
            if ownedLexicalDiagnostics || assignment {
                if let rejectedToken {
                    throw SPFailure.syntax("Unexpected token: \(rejectedToken)", start)
                }
                if let quotedRejectedToken, try simpleRejectionWordTail(from: cursor.offset) {
                    throw SPFailure.syntax("Unexpected token: \(quotedRejectedToken)", start)
                }
                if let numericRejectedToken, try terminalDigits() {
                    throw SPFailure.syntax("Unexpected token: \(numericRejectedToken)", start)
                }
                if ownedLexicalDiagnostics, assignment, standaloneBang {
                    try rejectOwnedLexical(byte, at: start)
                }
                if ownedLexicalDiagnostics, !assignment {
                    if byte == 60 || byte == 62 {
                        try rejectOwnedLexical(byte, at: start)
                    }
                    if byte == 61 {
                        throw SPFailure.syntax("Unexpected token: ==", start)
                    }
                }
            }
            throw SPFailure.unsupported(refusal, start)
        }
        guard let span = cursor.source.span(start, cursor.offset),
              cursor.span.contains(span) else { throw SPFailure.invalidOwnership }
        checkpoint?("\(owner)-validation", cursor.offset)
        try Task.checkCancellation()
        try budget.step(.validation)
        return .recovered(base, [SPRecovery(diagnostic: "Ignored single lax \(owner) suffix", span: span)])
    }

    // Only the entire suffix "!" or "! true" is admitted. No later token,
    // filter, callback, or frame can be selected by this recovery path.
    private mutating func recoverExclamation(_ base: LiquidExpression,
                                             checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPExpressionOutcome {
        let start = cursor.offset
        checkpoint?("suffix", start)
        try Task.checkCancellation()
        if nativeOutputGrammar, ownedLexicalDiagnostics { _ = try following() }
        try advance()
        try budget.step(.expression)
        try skipRecoveryWhitespace()
        // Only a standalone terminal exclamation is admitted. A second
        // token is the explicitly deferred malformed-tail policy, not an
        // expression or boolean literal which may be silently discarded.
        if cursor.current != nil {
            checkpoint?("rejection", cursor.offset)
            try Task.checkCancellation()
            if nativeOutputGrammar, ownedLexicalDiagnostics {
                try rejectOwnedLexical(33, at: start)
            }
            throw SPFailure.unsupported("unapproved lax suffix", start)
        }
        checkpoint?("validation", cursor.offset)
        try Task.checkCancellation()
        guard let span = cursor.source.span(start, cursor.offset), cursor.span.contains(span) else {
            throw SPFailure.invalidOwnership
        }
        try budget.step(.validation)
        return .recovered(base, [SPRecovery(diagnostic: "Ignored standalone exclamation suffix", span: span)])
    }

    // Admit the reviewed ASCII digit-leading root as a terminal output,
    // or a plain ASCII root followed by a terminal adjacent dotted lookup.
    // The shared iterative primary machine owns the lookup; bracket/filter
    // tails remain outside this slice. Failed lookahead remains charged.
    private mutating func laxDigitLeadingRoot(checkpoint: (@Sendable (String, Int) -> Void)?) throws -> Term? {
        let start = cursor.offset, end = cursor.span.end.offset
        var position = start
        checkpoint?("digit-lookahead", position)
        try Task.checkCancellation()
        while position < end {
            try budget.step(.expression)
            guard isDigit(cursor.source.bytes[position]) else { break }
            position += 1
        }
        if position < end { try budget.step(.expression) }
        guard position < end,
              nativeOutputGrammar ? identifierStart(cursor.source.bytes[position]) :
                  isASCIILetterOrUnderscore(cursor.source.bytes[position]) else {
            checkpoint?("digit-rejection", position)
            try Task.checkCancellation()
            return nil
        }
        var containsDash = false
        while position < end {
            try budget.step(.expression)
            let byte = cursor.source.bytes[position]
            // Native output uses the retained number-then-identifier
            // continuation domain (including UTF-8 bytes, not hyphen).
            // Preserve the historical probe's narrower, old lexical policy.
            let continues = nativeOutputGrammar ? (identifierStart(byte) || isDigit(byte)) :
                (isASCIILetterOrUnderscore(byte) || isDigit(byte) || byte == 45)
            guard continues else { break }
            if byte == 45 { containsDash = true }
            position += 1
        }
        let tokenEnd = position
        let dotted: Bool
        if tokenEnd < end {
            try budget.step(.expression)
            dotted = !containsDash && cursor.source.bytes[tokenEnd] == 46
        } else {
            dotted = false
        }
        if !dotted && !nativeOutputGrammar {
            while position < end {
                try budget.step(.expression)
                guard isASCIISpace(cursor.source.bytes[position]) else { break }
                position += 1
            }
            guard position == end else {
                checkpoint?("digit-rejection", position)
                try Task.checkCancellation()
                return nil
            }
        }
        let name = cursor.source.value(start..<tokenEnd)
        while cursor.offset < tokenEnd { try advance() }
        let root = try make(.variable(name))
        let result: Term
        if nativeOutputGrammar || dotted {
            // Hand the admitted root to the same iterative lookup machine.
            // The native complete-output route may continue through brackets
            // and then the ordinary filter-list grammar, never through an
            // unreviewed suffix. System accesses retain their profile gate.
            result = try primaryMachine(.lookup(root, remaining: depthLimit,
                                                allowBracket: nativeOutputGrammar, rangeEndpoint: false))
            let terminalSuffix: Bool
            if nativeOutputGrammar, precededBySpace() {
                terminalSuffix = try terminalIdentifier()
            } else { terminalSuffix = false }
            guard cursor.current == nil || (nativeOutputGrammar && cursor.current == 124) || terminalSuffix else {
                checkpoint?("digit-rejection", cursor.offset)
                try Task.checkCancellation()
                if nativeOutputGrammar, precededBySpace(), let byte = cursor.current,
                   identifierStart(byte), try simpleRejectionWordTail(from: cursor.offset) {
                    let offset = cursor.offset
                    let lexeme = try headerBoundaryLexeme(outputToken: true)
                    throw SPFailure.syntax("Unexpected token: \(lexeme.display)", offset)
                }
                throw SPFailure.unsupported("unapproved digit-leading lookup tail", cursor.offset)
            }
        } else {
            while cursor.offset < end { try advance() }
            result = root
        }
        guard let span = cursor.source.span(start, tokenEnd), cursor.span.contains(span) else {
            throw SPFailure.invalidOwnership
        }
        checkpoint?("digit-validation", tokenEnd)
        try Task.checkCancellation()
        try budget.step(.validation)
        return Term(result.expression, depth: result.depth,
                    recovery: SPRecovery(diagnostic: "Interpreted digit-leading lax root", span: span))
    }

    private func isASCIILetterOrUnderscore(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
    }

    // An empty pair of parentheses may be ignored only as the complete suffix
    // of an already authorized output primary. Arguments and later filters
    // remain terminal; no identifier or delimiter search is performed.
    private mutating func recoverEmptyCall(_ base: LiquidExpression,
                                            checkpoint: (@Sendable (String, Int) -> Void)?) throws -> SPExpressionOutcome {
        let start = cursor.offset
        checkpoint?("call-suffix", start)
        try Task.checkCancellation()
        try advance()
        try budget.step(.expression)
        guard cursor.current == 41 else {
            checkpoint?("call-rejection", cursor.offset)
            try Task.checkCancellation()
            throw SPFailure.unsupported("unapproved lax suffix", start)
        }
        try advance()
        try skipRecoveryWhitespace()
        guard cursor.current == nil, let span = cursor.source.span(start, cursor.offset), cursor.span.contains(span) else {
            checkpoint?("call-rejection", cursor.offset)
            try Task.checkCancellation()
            throw SPFailure.unsupported("unapproved lax suffix", start)
        }
        checkpoint?("call-validation", cursor.offset)
        try Task.checkCancellation()
        try budget.step(.validation)
        return .recovered(base, [SPRecovery(diagnostic: "Ignored empty call suffix", span: span)])
    }

    // The source is immutable and the cursor remains inside its owned span.
    // Scan at most 256 ASCII bytes between cancellation/budget checkpoints;
    // charge every consumed byte plus each terminating inspection.
    private mutating func skipRecoveryWhitespace() throws {
        let end = cursor.span.end.offset
        while cursor.offset < end {
            let start = cursor.offset
            let stop = min(end, start + min(256, end - start))
            var next = start
            while next < stop, isASCIISpace(cursor.source.bytes[next]) { next += 1 }
            let consumed = next - start
            if consumed > 0 {
                try budget.step(.expression, by: consumed)
                try cursor.advance(to: next)
            }
            if next < stop {
                try budget.step(.expression)
                return
            }
        }
    }

    // Only classify a suffix at its current owned byte; do not seek or consume
    // later source. The adjacency check binds a repeated quote to the just
    // completed filter argument and a numeric dot to its literal token.
    private mutating func terminalLaxSuffixReason(_ byte: UInt8, base: LiquidExpression,
                                                  hasFilters: Bool) throws -> String? {
        guard (hasFilters && (byte == 34 || byte == 39)) || (!hasFilters && byte == 46),
              cursor.offset > cursor.span.start.offset else { return nil }
        try budget.step(.expression)
        let previous = cursor.source.bytes[cursor.offset - 1]
        if hasFilters, (byte == 34 || byte == 39), previous == byte {
            return "Unexpected quoted token after filter"
        }
        if !hasFilters, byte == 46, isDigit(previous), case .literal(.integer(_)) = base {
            let next = try following()
            if next == nil || next == 46 || next.map(isASCIISpace) == true {
                return "Unexpected numeric suffix"
            }
        }
        return nil
    }

    // Classify only the current, already rejected expression suffix. The
    // retained header lexeme reader provides token spelling, never a new
    // executable production. Do not scan for a later expression or lexical
    // error; whole-owner lexical precedence is still a separate obligation.
    // At an already rejected strict filtered tail, a complete quoted
    // token may be followed immediately by a lexically invalid dollar
    // (or a plus in the native complete-output owner).
    // Inspect only that token and following trivia; do not grant any
    // executable authority or scan past a different next token.
    private mutating func rejectDollarAfterQuotedTail(delimiter: UInt8) throws {
        let start = cursor.offset
        let end = cursor.span.end.offset
        var position = start + 1
        while position < end {
            try budget.step(.expression)
            if cursor.source.bytes[position] == delimiter { break }
            position += 1
        }
        guard position < end else { return }
        position += 1
        while position < end {
            try budget.step(.expression)
            let byte = cursor.source.bytes[position]
            if !isASCIISpace(byte) {
                if byte == 36 || (nativeOutputGrammar && (byte == 43 || (byte == 63 && mode == .strict))) {
                    try rejectOwnedLexical(byte, at: position)
                }
                return
            }
            position += 1
        }
    }

    // Lexically impossible bytes at a rejected value transition. The
    // filter-junk/partial recovery productions run at their own boundaries
    // before this helper; it grants no additional executable authority.
    private func definitelyInvalidValueByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 38, 42, 43, 59, 64, 92, 94, 96: return true
        case 63: return mode != .strict2
        case 35: return mode == .strict2 || nativeOutputGrammar
        default: return false
        }
    }

    private mutating func classifyRejectedValueTail(_ byte: UInt8, output: Bool,
                                                     assignment: Bool) throws {
        let start = cursor.offset
        if nativeOwnedGrammar, ownedLexicalDiagnostics,
           definitelyInvalidValueByte(byte), byte != 63 {
            try rejectOwnedLexical(byte, at: start)
        }
        if nativeOutputGrammar, ownedOutputDiagnostics, byte == 63 {
            if mode != .strict2 { try rejectOwnedLexical(byte, at: start) }
            try budget.step(.expression)
            throw SPFailure.syntax("Expected end_of_string but found question", start)
        }
        if assignment, nativeOwnedGrammar {
            if byte == 63, try simpleRejectionWordTail(from: start + 1) {
                if mode == .strict2 {
                    try budget.step(.expression)
                    throw SPFailure.syntax("Expected end_of_string but found question", start)
                }
                if ownedLexicalDiagnostics { try rejectOwnedLexical(byte, at: start) }
            }
            if identifierStart(byte), let name = try headerWord(at: start),
               let keyword = Self.headerKeyword(name.string), keyword != "raw",
               try simpleRejectionWordTail(from: start + name.utf8Count) {
                try budget.step(.expression)
                throw SPFailure.syntax("Unexpected token: \(keyword)", start)
            }
        }
        if output, nativeOutputGrammar, ownedOutputDiagnostics, byte == 33, try following() == 61 {
            if mode == .strict2 {
                try budget.step(.expression)
                throw SPFailure.syntax("Expected end_of_string but found comparison", start)
            }
            try rejectOwnedLexical(byte, at: start)
        }
        if byte == 33, try following() != 61 {
            if ownedLexicalDiagnostics { try rejectOwnedLexical(byte, at: start) }
            if assignment {
                // Inner liquid assignment has no retained original header
                // presentation in the legacy route. Keep its lexical error
                // explicitly unmapped rather than inventing a source anchor.
                try budget.step(.expression)
                throw LexerError.unexpectedCharacter("!", position: start)
            }
        }
        if byte == 45, !(try nextIsDigit()), mode != .lax {
            if mode == .strict2 {
                try budget.step(.expression)
                throw SPFailure.syntax("Expected end_of_string but found dash", start)
            }
            if ownedLexicalDiagnostics { try rejectOwnedLexical(byte, at: start) }
            if assignment {
                try budget.step(.expression)
                throw LexerError.unexpectedCharacter("-", position: start)
            }
        }
        if mode != .lax, byte == 60 || byte == 62 {
            if mode == .strict2 {
                try budget.step(.expression)
                throw SPFailure.syntax("Expected end_of_string but found comparison", start)
            }
            if output, ownedLexicalDiagnostics { try rejectOwnedLexical(byte, at: start) }
            let lexeme = try headerBoundaryLexeme(afterValue: true, outputToken: output)
            throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
        }
        if mode != .lax, byte == 61 {
            let doubled = try following() == 61
            if !doubled || output {
                try budget.step(.expression)
                let reason = mode == .strict2 && doubled
                    ? "Expected end_of_string but found comparison" : "Unexpected token: =="
                throw SPFailure.syntax(reason, start)
            }
        }
        if mode == .strict2, isDigit(byte) {
            let lexeme = try headerBoundaryLexeme(afterValue: true, outputToken: output)
            if lexeme.kind == "number" {
                throw SPFailure.syntax("Expected end_of_string but found number", start)
            }
            throw SPFailure.unsupported("expression suffix", start)
        } else if mode == .strict || (mode == .lax && identifierStart(byte)) {
            if identifierStart(byte) || isDigit(byte) || byte == 34 || byte == 39 {
                let lexeme = try headerBoundaryLexeme(afterValue: true, outputToken: output)
                if let kind = lexeme.kind, ["id", "number", "string"].contains(kind) {
                    throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
                }
                throw SPFailure.unsupported("expression suffix", start)
            }
        }
    }

    private mutating func strictSuffixReason(_ byte: UInt8) throws -> String? {
        switch byte {
        case 33: return "Unexpected character !"
        case 34, 39: return "Expected end_of_string but found string"
        case 40: return "Expected end_of_string but found open_round"
        case 46: return try following() == 46 ? "Expected end_of_string but found dotdot" : "Expected end_of_string but found dot"
        default: return identifierStart(byte) ? "Expected end_of_string but found id" : nil
        }
    }

    // Each comparison is collected before building the bounded right-associated
    // tree. No partial tree can escape on a limit or syntax failure.
    mutating func condition(checkpoint: (@Sendable (String, Int) -> Void)? = nil) throws -> LiquidExpression {
        parsingCondition = true
        defer { parsingCondition = false }
        var terms: [Term] = [try comparison()]
        var operators: [BinaryOp] = []
        while true {
            if mode == .lax, nativeOwnedGrammar {
                while cursor.current == 41 { try advance(); try skipSpace() }
            }
            guard cursor.current != nil else { break }
            if mode == .lax, !precededBySpace(), !nativeOwnedGrammar {
                throw SPFailure.unsupported("adjacent lax logical operator", cursor.offset)
            }
            let op: BinaryOp
            if try consumeWord("and") {
                op = .and
            } else if try consumeWord("or") {
                op = .or
            } else {
                if mode != .lax, let error = try strictTrailingLexicalError() {
                    throw SPFailure.syntax(error.reason, error.offset)
                }
                // In strict modes an immediately encountered identifier or
                // opening parenthesis is a terminal trailing token. Classify
                // that token in place; do not scan for a later expression.
                if mode != .lax, let byte = cursor.current,
                   let reason = try strictConditionSuffixReason(byte) {
                    throw SPFailure.syntax(reason, cursor.offset)
                }
                if nativeOwnedGrammar, let byte = cursor.current,
                   byte == 33, try following() != 61 {
                    try rejectOwnedLexical(byte, at: cursor.offset)
                }
                throw SPFailure.unsupported("condition suffix", cursor.offset)
            }
            guard operators.count + 1 < depthLimit else {
                throw LiquidError.limitExceeded("nestingDepth")
            }
            try budget.step(.expression)
            operators.append(op)
            try skipSpace()
            terms.append(try comparison())
        }
        var result = terms[terms.count - 1]
        for index in operators.indices.reversed() {
            if index.isMultiple(of: 32) {
                checkpoint?("construction", index)
                try Task.checkCancellation()
            }
            try budget.step(.validation)
            let depth = 1 + max(terms[index].depth, result.depth)
            guard depth <= depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
            try budget.step(.expression)
            result = Term(.binary(left: terms[index].expression, op: operators[index],
                                  right: result.expression), depth: depth)
        }
        return result.expression
    }

    // Strict Ruby tokenizes the complete owned header before reporting a
    // parser error. Inspect only for invalid lexical bytes after a condition
    // has already failed; quoted contents stay inert and no expression is
    // constructed, recovered, or selected from this scan.
    private mutating func strictTrailingLexicalError() throws -> (reason: String, offset: Int)? {
        var index = cursor.offset
        let end = cursor.span.end.offset
        var quote: UInt8?
        while index < end {
            try budget.step(.expression)
            let byte = cursor.source.bytes[index]
            if let delimiter = quote {
                if byte == delimiter { quote = nil }
                index += 1
                continue
            }
            if byte == 34 || byte == 39 {
                quote = byte
                index += 1
                continue
            }
            switch byte {
            case 60, 62:
                if index + 1 < end {
                    try budget.step(.expression)
                    let next = cursor.source.bytes[index + 1]
                    if next == 61 || (byte == 60 && next == 62) {
                        index += 2
                        continue
                    }
                }
                index += 1
                continue
            case 33, 61:
                if index + 1 < end {
                    try budget.step(.expression)
                    if cursor.source.bytes[index + 1] == 61 {
                        index += 2
                        continue
                    }
                }
            case 35, 36, 38, 42, 43, 59, 64, 92, 94, 96, 126:
                break
            default:
                index += 1
                continue
            }
            return ("Unexpected character \(String(decoding: [byte], as: UTF8.self))", index)
        }
        return nil
    }

    private mutating func strictConditionSuffixReason(_ byte: UInt8) throws -> String? {
        if nativeOwnedGrammar, identifierStart(byte),
           let name = try headerWord(at: cursor.offset) {
            // A reserved header token is not an identifier suffix. The
            // complete condition has already failed, and the strict lexical
            // precedence scan has run before reaching this projection.
            if let keyword = Self.headerKeyword(name.string) {
                try budget.step(.expression)
                return "Unexpected token: \(keyword)"
            }
            if mode == .strict, literal(named: name) != nil {
                try budget.step(.expression)
                return "Unexpected token: identifier(\(name))"
            }
        }
        if let reason = try strictSuffixReason(byte) { return reason }
        let token: String
        switch byte {
        case 41: token = "close_round"
        case 44: token = "comma"
        case 45: token = try nextIsDigit() ? "number" : "dash"
        case 48...57: token = "number"
        case 58: token = "colon"
        case 63: token = "question"
        case 93: token = "close_square"
        case 124: token = "pipe"
        default: return nil
        }
        try budget.step(.expression)
        return "Expected end_of_string but found \(token)"
    }

    private mutating func comparison() throws -> Term {
        let left = try conditionOperand()
        // The legacy strict parser treats a lone equals as a comparison
        // requiring a right operand. Preserve the measured terminal case.
        if nativeOwnedGrammar, mode != .lax, cursor.current == 61,
           try following() != 61, try onlyWhitespace(from: cursor.offset + 1) {
            try advance()
            try skipSpace()
            let reason = mode == .strict2 ? "[:end_of_string] is not a valid expression" : "Unexpected token: %}"
            throw SPFailure.syntax(reason, cursor.offset)
        }
        if let op = try comparisonOperator() {
            try skipSpace()
            if nativeOwnedGrammar, cursor.current == nil, mode != .strict2 {
                throw SPFailure.syntax("Unexpected token: %}", cursor.offset)
            }
            let right = try conditionOperand()
            try budget.step(.validation)
            let depth = 1 + max(left.depth, right.depth)
            guard depth <= depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
            try budget.step(.expression)
            return Term(.binary(left: left.expression, op: op, right: right.expression), depth: depth)
        }
        // SP-D29: a single equals at the current owned position is an
        // unknown operator in lax conditions, never an equality comparison.
        // Unlike the separately admitted identifier-operator rule below, a
        // right operand is required and no later expression is searched for.
        if mode == .lax, cursor.current == 61 {
            try advance()
            try skipSpace()
            let right: Term
            if try cursor.current == nil || atLogicalWord() {
                guard nativeOwnedGrammar else {
                    throw SPFailure.unsupported("missing single-equals operand", cursor.offset)
                }
                right = try make(.literal(.null))
            } else {
                right = try conditionOperand()
            }
            try budget.step(.validation)
            let depth = 1 + max(left.depth, right.depth)
            guard depth <= depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
            try budget.step(.expression)
            return Term(.unknownCondition(left: left.expression, name: InlineString("="), right: right.expression), depth: depth)
        }
        // An unknown operator is admitted only at the current, separated
        // identifier token in a lax condition. Logical operators belong to
        // the surrounding condition grammar; never search for an operator.
        guard mode == .lax, precededBySpace(), let byte = cursor.current,
              identifierStart(byte), try !atLogicalWord() else { return left }
        let operatorStart = cursor.offset
        let name = try identifier()
        // The native header owns a reserved-token classification distinct
        // from the filter-name context (which intentionally admits raw).
        // Never construct unknownCondition for a reserved header token.
        if nativeOwnedGrammar, let keyword = Self.headerKeyword(name.string) {
            throw SPFailure.syntax("Unexpected token: \(keyword)", operatorStart)
        }
        guard literal(named: name) == nil ||
                (nativeOwnedGrammar && Self.headerKeyword(name.string) == nil) else {
            throw SPFailure.unsupported("condition suffix", operatorStart)
        }
        try skipSpace()
        let right: Term
        if try cursor.current == nil || atLogicalWord() {
            right = try make(.literal(.null))
        } else {
            right = try conditionOperand()
        }
        try budget.step(.validation)
        let depth = 1 + max(left.depth, right.depth)
        guard depth <= depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
        try budget.step(.expression)
        return Term(.unknownCondition(left: left.expression, name: name, right: right.expression), depth: depth)
    }

    // Bounded lookahead at the current token; it consumes no source and
    // charges each inspected byte even when the candidate does not match.
    private mutating func atLogicalWord() throws -> Bool {
        for word: StaticString in ["and", "or"] {
            let length = word.utf8CodeUnitCount
            guard cursor.span.end.offset - cursor.offset >= length else { continue }
            var matches = true
            for index in 0..<length {
                try budget.step(.expression)
                if cursor.source.bytes[cursor.offset + index] != word.utf8Start[index] { matches = false; break }
            }
            guard matches else { continue }
            let end = cursor.offset + length
            if end == cursor.span.end.offset { return true }
            try budget.step(.expression)
            let next = cursor.source.bytes[end]
            if !(identifierStart(next) || isDigit(next) || next == 45 || next == 63) { return true }
        }
        return false
    }

    // Strict Liquid tokenizes the complete bare `contains` word as a
    // comparison token, not an operand. This check is condition-only and
    // does not reinterpret property names, quoted keys or longer names.
    private mutating func conditionOperand() throws -> Term {
        try skipSpace()
        if mode != .lax, let byte = cursor.current,
           let reason = try strictInvalidConditionOperand(byte) {
            throw SPFailure.syntax(reason, cursor.offset)
        }
        let word: StaticString = "contains"
        let length = word.utf8CodeUnitCount
        if mode != .lax, cursor.current == 99, cursor.span.end.offset - cursor.offset >= length {
            var matches = true
            for index in 0..<length {
                try budget.step(.expression)
                if cursor.source.bytes[cursor.offset + index] != word.utf8Start[index] { matches = false; break }
            }
            let end = cursor.offset + length
            if matches, end == cursor.span.end.offset ||
                !(identifierStart(cursor.source.bytes[end]) || isDigit(cursor.source.bytes[end]) ||
                  cursor.source.bytes[end] == 45 || cursor.source.bytes[end] == 63) {
                throw SPFailure.syntax("[:comparison, \"contains\"] is not a valid expression", cursor.offset)
            }
        }
        var skippedOpeners = 0
        if mode == .lax, nativeOwnedGrammar {
            while try laxConditionOpeningIsFragment() {
                skippedOpeners += 1
                guard skippedOpeners < depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
                try advance()
            }
        }
        let operandStart = cursor.offset
        var term = try primary(remaining: depthLimit - skippedOpeners)
        if mode == .lax, nativeOwnedGrammar, case .literal = term.expression,
           operandStart < cursor.offset {
            let first = cursor.source.bytes[operandStart]
            let adjacentClose = cursor.current == 41 && !precededBySpace()
            if (identifierStart(first) && (skippedOpeners > 0 || adjacentClose)) ||
                (isDigit(first) && adjacentClose) {
                var spellingEnd = cursor.offset
                while spellingEnd > operandStart && isASCIISpace(cursor.source.bytes[spellingEnd - 1]) {
                    try budget.step(.expression); spellingEnd -= 1
                }
                term = try make(.variable(cursor.source.value(operandStart..<spellingEnd)))
            }
        }
        if nativeOwnedGrammar, mode == .lax, cursor.current == 38 {
            try discardLaxConditionAmpersandFragment()
        }
        if nativeOwnedGrammar, cursor.current == 124 {
            // The retained lax condition grammar discards a filter tail.
            // Admit only the measured bounded one-name lexical suffix;
            // it cannot become a Filter, lookup, or executable operand.
            let pipe = cursor.offset
            if mode == .lax || mode == .strict {
                // In lax conditions the retained lexer treats adjacent
                // pipes as filter tokens, not boolean OR. Admit the same
                // terminal one-name proof after a pair; no RHS is parsed,
                // no filter executes and no later owner is granted.
                if mode == .lax, try following() == 124 {
                    var terminal = pipe + 2
                    try rejectionSkipSpace(&terminal)
                    if let word = try headerWord(at: terminal),
                       Self.headerKeyword(word.string) == nil || word.equals("true") || word.equals("false"),
                       try onlyWhitespace(from: terminal + word.utf8Count) {
                        while cursor.current != nil { try advance() }
                        try Task.checkCancellation()
                        try budget.step(.validation)
                        return term
                    }
                }
                var tokenStart = pipe + 1
                while tokenStart < cursor.span.end.offset && isASCIISpace(cursor.source.bytes[tokenStart]) {
                    try budget.step(.expression); tokenStart += 1
                }
                // Failed lookahead leaves the original cursor in place.
                // Existing whole-header lexical precedence still applies.
                if try terminalIdentifier(at: tokenStart) {
                    if mode == .strict { throw SPFailure.syntax("Unexpected token: |", pipe) }
                    try advance()
                    try skipSpace()
                    _ = try identifier(header: true)
                    try skipSpace()
                    guard cursor.current == nil else { throw SPFailure.invalidOwnership }
                    try Task.checkCancellation()
                    try budget.step(.validation)
                    return term
                }
                // A lexically proved sequence of ordinary filter names
                // and simple original arguments is still discarded condition
                // markup in lax mode, never a filter or lookup execution.
                if try simpleRejectionFilterTail(from: pipe, allowArgument: mode == .lax) {
                    if mode == .strict { throw SPFailure.syntax("Unexpected token: |", pipe) }
                    try headerDiscardRemainder()
                    try Task.checkCancellation()
                    try budget.step(.validation)
                    return term
                }
            }
        }
        return term
    }

    // Adjacent scalar condition fragments are not grouped expressions.
    // Preserve actual ranges and use only bounded original-token lookahead.
    private mutating func laxConditionOpeningIsFragment() throws -> Bool {
        guard cursor.current == 40, let first = try following(),
              identifierStart(first) || isDigit(first) || first == 40 else { return false }
        if first == 40 { return true }
        var position = cursor.offset + 1
        while let byte = try rejectionByte(at: position),
              identifierStart(byte) || isDigit(byte) || byte == 45 || byte == 63 {
            position += 1
        }
        try rejectionSkipSpace(&position)
        if try rejectionByte(at: position) == 46, position + 1 < cursor.span.end.offset,
           cursor.source.bytes[position + 1] == 46 {
            try budget.step(.expression)
            return false
        }
        return true
    }

    // Only the already-owned lax condition grammar discards ampersand
    // fragments. Resume at an actual logical word, never inside a quote.
    private mutating func discardLaxConditionAmpersandFragment() throws {
        var quote: UInt8?
        while let byte = cursor.current {
            if let active = quote {
                try advance()
                if byte == active { quote = nil }
                continue
            }
            if byte == 34 || byte == 39 { quote = byte; try advance(); continue }
            if byte == 97 || byte == 111 {
                let previous = cursor.offset > cursor.span.start.offset
                    ? cursor.source.bytes[cursor.offset - 1] : UInt8(32)
                if !identifierStart(previous) && !isDigit(previous) && previous != 45 && previous != 63,
                   try atLogicalWord() { break }
            }
            try advance()
        }
        guard quote == nil else { throw SPFailure.syntax("Unclosed condition fragment", cursor.offset) }
        try Task.checkCancellation()
    }

    // Recognize only the current invalid token in an owned strict condition.
    // A later token is never searched for or projected into an expression.
    private mutating func strictInvalidConditionOperand(_ byte: UInt8) throws -> String? {
        if let reason = try strictUnexpectedConditionCharacter(byte) { return reason }
        let token: String
        let kind: String
        switch byte {
        case 41: kind = "close_round"; token = ")"
        case 44: kind = "comma"; token = ","
        case 58: kind = "colon"; token = ":"
        case 63: kind = "question"; token = "?"
        case 124: kind = "pipe"; token = "|"
        case 45:
            if try nextIsDigit() { return nil }
            kind = "dash"; token = "-"
        case 33:
            guard try following() == 61 else { return nil }
            kind = "comparison"; token = "!="
        case 61:
            guard try following() == 61 else { return nil }
            kind = "comparison"; token = "=="
        case 60:
            let next = try following()
            kind = "comparison"; token = next == 61 ? "<=" : next == 62 ? "<>" : "<"
        case 62:
            kind = "comparison"; token = try following() == 61 ? ">=" : ">"
        default: return nil
        }
        try budget.step(.expression)
        return "[:\(kind), \"\(token)\"] is not a valid expression"
    }

    private mutating func strictUnexpectedConditionCharacter(_ byte: UInt8) throws -> String? {
        switch byte {
        case 33, 61:
            if try following() == 61 { return nil }
        case 35, 36, 38, 42, 59, 64, 92, 94, 96, 126:
            break
        default:
            return nil
        }
        try budget.step(.expression)
        return "Unexpected character \(String(decoding: [byte], as: UTF8.self))"
    }

    private mutating func comparisonOperator() throws -> BinaryOp? {
        if cursor.current == 99 {
            if mode == .lax, !precededBySpace(), !nativeOwnedGrammar {
                throw SPFailure.unsupported("adjacent lax comparison operator", cursor.offset)
            }
            if try consumeWord("contains") { return .contains }
        }
        guard let first = cursor.current else { return nil }
        let second = try following()
        let op: BinaryOp
        let width: Int
        switch (first, second) {
        case (61, 61): op = .equals; width = 2
        case (33, 61): op = .notEquals; width = 2
        case (60, 62): op = .notEquals; width = 2
        case (60, 61): op = .lessThanOrEqual; width = 2
        case (62, 61): op = .greaterThanOrEqual; width = 2
        case (60, _): op = .lessThan; width = 1
        case (62, _): op = .greaterThan; width = 1
        default: return nil
        }
        for _ in 0..<width { try advance() }
        try budget.step(.expression)
        return op
    }

    // Rejection-only, nonconsuming lookahead. Each inspected byte is
    // charged. These helpers never create a token array or executable AST,
    // never search outside the owned span and never retry a grammar.
    private mutating func rejectionByte(at position: Int) throws -> UInt8? {
        guard position >= cursor.offset, position <= cursor.span.end.offset else {
            throw SPFailure.invalidOwnership
        }
        try budget.step(.expression)
        return position < cursor.span.end.offset ? cursor.source.bytes[position] : nil
    }

    private mutating func rejectionSkipSpace(_ position: inout Int) throws {
        while let byte = try rejectionByte(at: position), isASCIISpace(byte) {
            position += 1
        }
    }

    private mutating func rejectionWordEnd(at start: Int) throws -> Int? {
        guard let first = try rejectionByte(at: start), isASCIILetterOrUnderscore(first) else { return nil }
        var position = start + 1
        while let byte = try rejectionByte(at: position), isASCIILetterOrUnderscore(byte) || isDigit(byte) {
            position += 1
        }
        let word = cursor.source.value(start..<position)
        guard Self.headerKeyword(word.string) == nil else { return nil }
        return position
    }

    // Lexically simple tails after a grammar rejection. These proofs do
    // not consume the real cursor, admit ASTs, or search for a new owner.
    // The existing budget charges every observed byte.
    private mutating func simpleRejectionWordTail(from start: Int) throws -> Bool {
        if try onlyWhitespace(from: start) { return true }
        var position = start
        try rejectionSkipSpace(&position)
        while position < cursor.span.end.offset {
            guard let end = try rejectionWordEnd(at: position) else { return false }
            position = end
            if position == cursor.span.end.offset { return true }
            guard let byte = try rejectionByte(at: position), isASCIISpace(byte) else { return false }
            try rejectionSkipSpace(&position)
        }
        return true
    }

    private mutating func rejectionLookupEnd(at start: Int) throws -> Int? {
        guard var position = try rejectionWordEnd(at: start) else { return nil }
        while try rejectionByte(at: position) == 46 {
            guard let next = try rejectionWordEnd(at: position + 1) else { return nil }
            position = next
        }
        return position
    }

    private mutating func simpleRejectionFilterTail(from start: Int, allowArgument: Bool = false) throws -> Bool {
        var position = start
        try rejectionSkipSpace(&position)
        guard try rejectionByte(at: position) == 124 else { return false }
        while try rejectionByte(at: position) == 124 {
            position += 1
            try rejectionSkipSpace(&position)
            guard let nameEnd = try rejectionWordEnd(at: position) else { return false }
            position = nameEnd
            try rejectionSkipSpace(&position)
            if allowArgument, try rejectionByte(at: position) == 58 {
                position += 1
                try rejectionSkipSpace(&position)
                guard let argumentEnd = try rejectionLookupEnd(at: position) else { return false }
                position = argumentEnd
                try rejectionSkipSpace(&position)
            }
        }
        return position == cursor.span.end.offset
    }

    private mutating func simpleRejectedCallTail() throws -> Bool {
        guard cursor.current == 40 else { return false }
        var position = cursor.offset + 1
        try rejectionSkipSpace(&position)
        if let argumentEnd = try rejectionLookupEnd(at: position) {
            position = argumentEnd
            try rejectionSkipSpace(&position)
            guard try rejectionByte(at: position) == 41 else { return false }
            return try onlyWhitespace(from: position + 1)
        }
        guard try rejectionByte(at: position) == 41 else { return false }
        position += 1
        try rejectionSkipSpace(&position)
        // A terminal empty named call is also outside the public Liquid
        // language. The older experimental recovery is not this contract.
        if position == cursor.span.end.offset { return true }
        guard try rejectionByte(at: position) == 124 else { return false }
        position += 1
        try rejectionSkipSpace(&position)
        guard let nameEnd = try rejectionWordEnd(at: position) else { return false }
        if try onlyWhitespace(from: nameEnd) { return true }
        position = nameEnd
        try rejectionSkipSpace(&position)
        if try rejectionByte(at: position) == 58 {
            position += 1
            try rejectionSkipSpace(&position)
            guard let argumentEnd = try rejectionLookupEnd(at: position) else { return false }
            position = argumentEnd
            try rejectionSkipSpace(&position)
        }
        if position == cursor.span.end.offset { return true }
        return try simpleRejectionFilterTail(from: position, allowArgument: true)
    }

    private mutating func rejectedDashFilterDollar() throws -> Int? {
        guard cursor.current == 45 else { return nil }
        var position = cursor.offset + 1
        guard let next = try rejectionByte(at: position), isASCIISpace(next) else { return nil }
        try rejectionSkipSpace(&position)
        guard let baseEnd = try rejectionWordEnd(at: position) else { return nil }
        position = baseEnd
        try rejectionSkipSpace(&position)
        guard try rejectionByte(at: position) == 124 else { return nil }
        position += 1
        try rejectionSkipSpace(&position)
        guard let nameEnd = try rejectionWordEnd(at: position) else { return nil }
        position = nameEnd
        guard try rejectionByte(at: position) == 36 else { return nil }
        if try onlyWhitespace(from: position + 1) { return position }
        var after = position + 1
        try rejectionSkipSpace(&after)
        guard try rejectionByte(at: after) == 41,
              try onlyWhitespace(from: after + 1) else { return nil }
        return position
    }

    private mutating func terminalSimpleQuotedSpelling(from start: Int, delimiter: UInt8) throws -> String? {
        // Whitespace immediately inside the opening quote has already
        // been charged by skipRecoveryWhitespace. Use the actual original
        // substring, including those bytes, for public presentation.
        guard start <= cursor.offset, start >= cursor.span.start.offset else { throw SPFailure.invalidOwnership }
        var position = cursor.offset
        while let byte = try rejectionByte(at: position) {
            if byte == delimiter {
                if try !onlyWhitespace(from: position + 1) {
                    guard try simpleRejectionFilterTail(from: position + 1, allowArgument: true) else { return nil }
                }
                try budget.step(.validation)
                return cursor.source.value(start..<position).string
            }
            guard isASCIILetterOrUnderscore(byte) || isDigit(byte) || isASCIISpace(byte) else { return nil }
            position += 1
        }
        return nil
    }

    private mutating func onlyWhitespace(from start: Int) throws -> Bool {
        guard start >= cursor.offset, start <= cursor.span.end.offset else { throw SPFailure.invalidOwnership }
        var position = start
        while position < cursor.span.end.offset {
            try budget.step(.expression)
            guard isASCIISpace(cursor.source.bytes[position]) else { return false }
            position += 1
        }
        return true
    }

    private mutating func terminalIdentifier(at start: Int? = nil) throws -> Bool {
        let position = start ?? cursor.offset
        guard let name = try headerWord(at: position),
              Self.headerKeyword(name.string) == nil else { return false }
        return try onlyWhitespace(from: position + name.utf8Count)
    }

    private mutating func terminalDigits() throws -> Bool {
        var position = cursor.offset
        while position < cursor.span.end.offset {
            try budget.step(.expression)
            guard isDigit(cursor.source.bytes[position]) else { break }
            position += 1
        }
        guard position > cursor.offset else { return false }
        return try onlyWhitespace(from: position)
    }

    private func precededByClosedQuote() -> Bool {
        guard cursor.offset > cursor.span.start.offset else { return false }
        let previous = cursor.source.bytes[cursor.offset - 1]
        return previous == 34 || previous == 39
    }

    private func precededBySpace() -> Bool {
        cursor.offset > cursor.span.start.offset && isASCIISpace(cursor.source.bytes[cursor.offset - 1])
    }

    private mutating func consumeWord(_ word: StaticString) throws -> Bool {
        let bytes = word.utf8Start
        let length = word.utf8CodeUnitCount
        guard cursor.span.end.offset - cursor.offset >= length else { return false }
        for index in 0..<length {
            try budget.step(.expression)
            guard cursor.source.bytes[cursor.offset + index] == bytes[index] else { return false }
        }
        let end = cursor.offset + length
        if end < cursor.span.end.offset {
            let next = cursor.source.bytes[end]
            if identifierStart(next) || isDigit(next) || next == 45 || next == 63 { return false }
        }
        for _ in 0..<length { try advance() }
        try skipSpace()
        return true
    }

    // The local parser-token reason is independent of the expression value.
    // Charge the rejecting transition and never convert operational failure.
    private mutating func rejectExpressionPrimary(kind: String, spelling: String) throws -> Never {
        try budget.step(.expression)
        let reason = mode == .strict2
            ? "[:\(kind), \"\(spelling)\"] is not a valid expression"
            : "Unexpected token: \(spelling)"
        throw SPFailure.syntax(reason, cursor.offset)
    }

    private mutating func filterArguments(positional: inout [LiquidExpression],
                                          named: inout [NamedFilterArgument],
                                          ownedExpressionDiagnostics: Bool = false) throws {
        var positions: [ScalarKey: Int] = [:]
        while true {
            // Pinned Variable accepts an absent list and a terminal comma
            // in strict2 and in the admitted lax forms.
            if cursor.current == nil || cursor.current == 124 {
                guard mode != .strict else { throw SPFailure.syntax("Expected filter argument", cursor.offset) }
                return
            }
            try budget.step(.expression)
            if let first = cursor.current, identifierStart(first) {
                let nameStart = cursor.offset
                let name = try identifier()
                try skipSpace()
                if nativeOwnedGrammar, mode == .strict2, name.equals("contains"), cursor.current != 58 {
                    try budget.step(.expression)
                    throw SPFailure.syntax("[:comparison, \"contains\"] is not a valid expression", nameStart)
                }
                if cursor.current == 58 {
                    try advance()
                    try requireArgument(ownedExpressionDiagnostics: ownedExpressionDiagnostics)
                    let argument = NamedFilterArgument(name: name.string,
                                                       value: try primary(remaining: depthLimit).expression)
                    let key = ScalarKey(argument.name)
                    if let index = positions[key] {
                        named[index] = argument
                    } else {
                        positions[key] = named.count
                        named.append(argument)
                    }
                } else {
                    positional.append(try namedPrimary(name, remaining: depthLimit).expression)
                }
            } else {
                try requireArgument(ownedExpressionDiagnostics: ownedExpressionDiagnostics)
                positional.append(try primary(remaining: depthLimit).expression)
            }
            guard cursor.current == 44 else { return }
            try advance()
            try skipSpace()
        }
    }

    private mutating func requireArgument(ownedExpressionDiagnostics: Bool) throws {
        try skipSpace()
        if ownedExpressionDiagnostics, cursor.current == 44 {
            try rejectExpressionPrimary(kind: "comma", spelling: ",")
        }
        if nativeOwnedGrammar, mode == .strict2, cursor.current == 58 {
            try rejectExpressionPrimary(kind: "colon", spelling: ":")
        }
        guard let byte = cursor.current, byte != 44, byte != 58, byte != 124 else {
            throw SPFailure.syntax("Expected filter argument", cursor.offset)
        }
    }

    // A continuation holds only the work the recursive call would resume.
    private enum PrimaryContinuation {
        case bracket(base: Term, remaining: Int, allowBracket: Bool, rangeEndpoint: Bool)
        case rangeStart(remaining: Int)
        case rangeEnd(start: Term)
    }

    private enum PrimaryState {
        case start(remaining: Int, rangeEndpoint: Bool)
        case named(InlineString, remaining: Int, rangeEndpoint: Bool)
        case lookup(Term, remaining: Int, allowBracket: Bool, rangeEndpoint: Bool)
        case completed(Term)
    }

    private mutating func primary(remaining: Int, rangeEndpoint: Bool = false) throws -> Term {
        try primaryMachine(.start(remaining: remaining, rangeEndpoint: rangeEndpoint))
    }

    private mutating func namedPrimary(_ name: InlineString, remaining: Int, rangeEndpoint: Bool = false) throws -> Term {
        try primaryMachine(.named(name, remaining: remaining, rangeEndpoint: rangeEndpoint))
    }

    private mutating func primaryMachine(_ initial: PrimaryState,
                                         terminalBareBracketStart: Int? = nil) throws -> Term {
        var state = initial
        // Every pushed child first passes its existing `remaining > 1` depth
        // admission. Pending count plus the child's remaining allowance is at
        // most the entry depth, so this stack is bounded by depthLimit - 1.
        var pending: [PrimaryContinuation] = []
        while true {
            switch state {
            case let .start(remaining, rangeEndpoint):
                guard remaining > 0 else { throw LiquidError.limitExceeded("nestingDepth") }
                try skipSpace()
                let start = cursor.offset
                guard let first = cursor.current else {
                    let reason = (mode == .strict2 && nativeOwnedGrammar) || (parsingCondition && mode != .lax)
                        ? "[:end_of_string] is not a valid expression" : "Expected expression"
                    throw SPFailure.syntax(reason, start)
                }
                if parsingCondition, mode != .lax, let reason = try strictInvalidConditionOperand(first) {
                    throw SPFailure.syntax(reason, start)
                }
                if first == 40 {
                    guard !rangeEndpoint else { throw SPFailure.syntax("Expected range endpoint", start) }
                    guard remaining > 1 else { throw LiquidError.limitExceeded("nestingDepth") }
                    guard pending.count < depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
                    try advance()
                    pending.append(.rangeStart(remaining: remaining))
                    state = .start(remaining: remaining - 1, rangeEndpoint: true)
                    continue
                }
                if rangeEndpoint && (first == 46 || first == 41 || first == 124 || first == 44) {
                    if nativeOwnedGrammar, mode == .strict2, first == 41 {
                        try rejectExpressionPrimary(kind: "close_round", spelling: ")")
                    }
                    throw SPFailure.syntax("Expected range endpoint", start)
                }
                let signedNumber = first == 45 ? try nextIsDigit() : false
                if isDigit(first) || signedNumber {
                    let value = try number(headerFragment: nativeOwnedGrammar && mode == .lax && !rangeEndpoint)
                    try skipSpace()
                    state = .completed(value)
                } else if first == 39 || first == 34 {
                    let value = try quoted(delimiter: first)
                    if parsingHeaderOperand {
                        // Tag-context literal primaries end at the quote.
                        state = .completed(value)
                    } else {
                        state = .lookup(value, remaining: remaining, allowBracket: false, rangeEndpoint: rangeEndpoint)
                    }
                } else if first == 91 {
                    if mode == .strict2 {
                        throw SPFailure.syntax("Bare bracket access is not allowed. Use self['...'] instead", start)
                    }
                    state = .lookup(try make(.variable(InlineString(""))), remaining: remaining,
                                    allowBracket: true, rangeEndpoint: rangeEndpoint)
                } else if first == 93 {
                    let reason = (nativeOwnedGrammar && mode == .strict2) || (parsingCondition && mode != .lax)
                        ? "[:close_square, \"]\"] is not a valid expression" : "Expected expression"
                    throw SPFailure.syntax(reason, start)
                } else {
                    if mode != .lax && first == 43 { throw SPFailure.syntax("Unexpected character +", start) }
                    if mode != .lax && first == 46 {
                        if (parsingCondition || (nativeOwnedGrammar && mode == .strict2)), try following() == 46 {
                            throw SPFailure.syntax("[:dotdot, \"..\"] is not a valid expression", start)
                        }
                        throw SPFailure.syntax("[:dot, \".\"] is not a valid expression", start)
                    }
                    if nativeOwnedGrammar, ownedLexicalDiagnostics {
                        // These bytes are not value tokens in this context.
                        // Reject locally; do not convert an arbitrary
                        // unsupported production into a public syntax error.
                        if definitelyInvalidValueByte(first) ||
                            (nativeOutputGrammar && mode != .strict2 && [60, 62].contains(first)) {
                            try rejectOwnedLexical(first, at: start)
                        }
                        if first == 33, try following() != 61 {
                            try rejectOwnedLexical(first, at: start)
                        }
                    }
                    if nativeOwnedGrammar, mode == .strict2, !parsingCondition {
                        if nativeOutputGrammar, first == 61 {
                            let doubled = try following() == 61
                            if !doubled || (cursor.span.end.offset - start > 2 && cursor.source.bytes[start + 2] == 61) {
                                throw SPFailure.syntax("Unexpected token: ==", start)
                            }
                        }
                        if [41, 44, 58, 63, 124, 45, 33, 61, 60, 62].contains(first),
                           let reason = try strictInvalidConditionOperand(first) {
                            throw SPFailure.syntax(reason, start)
                        }
                    }
                    var name = try identifier()
                    // In output markup the retained lexer treats contains
                    // as a comparison token, not a variable identifier.
                    if nativeOutputGrammar || (nativeOwnedGrammar && mode == .strict2 && !parsingCondition), name.equals("contains") {
                        try budget.step(.expression)
                        let reason = mode == .strict2
                            ? "[:comparison, \"contains\"] is not a valid expression"
                            : "Unexpected token: contains"
                        throw SPFailure.syntax(reason, start)
                    }
                    if parsingHeaderOperand, let keyword = Self.headerKeyword(name.string) {
                        switch keyword {
                        case "empty", "include", "for", "if", "elsif", "else", "unless", "case",
                             "when", "comment", "raw", "capture", "tablerow", "cycle":
                            name = InlineString(keyword)
                        default: throw SPFailure.syntax("Unexpected token: \(keyword)", start)
                        }
                    }
                    try skipSpace()
                    state = .named(name, remaining: remaining, rangeEndpoint: rangeEndpoint)
                }
            case let .named(name, remaining, rangeEndpoint):
                let hasLookup: Bool
                if cursor.current == 46 {
                    hasLookup = (rangeEndpoint || (parsingCondition && mode != .lax)) ? try following() != 46 : true
                } else {
                    hasLookup = cursor.current == 91
                }
                if !hasLookup, let literal = literal(named: name) {
                    state = .completed(try make(.literal(literal)))
                } else {
                    state = .lookup(try make(.variable(name)), remaining: remaining,
                                    allowBracket: true, rangeEndpoint: rangeEndpoint)
                }
            case let .lookup(value, remaining, allowBracket, rangeEndpoint):
                try skipSpace()
                guard let marker = cursor.current else { state = .completed(value); continue }
                switch marker {
                case 46:
                    if (rangeEndpoint || (parsingCondition && mode != .lax)), try following() == 46 {
                        state = .completed(value)
                        continue
                    }
                    try advance()
                    let dotEnd = cursor.offset
                    try skipSpace()
                    let propertyStart = cursor.offset
                    let result: Term
                    if cursor.current == 36 {
                        // Only the original adjacent .$ spelling grants system
                        // grammar authority. A bracket key is never converted.
                        result = try systemAccess(value, afterDot: dotEnd, limit: remaining)
                    } else {
                        if ownedOutputDiagnostics, cursor.current == nil, mode != .strict2 {
                            try budget.step(.expression)
                            throw SPFailure.syntax("Unexpected token: }}", propertyStart)
                        }
                        // A number, bracket or second dot is not an
                        // identifier token after a qualified-name separator.
                        // Keep the rejection local to the already-owned
                        // expression and use the bounded lexeme vocabulary.
                        if nativeOutputGrammar, let byte = cursor.current,
                           isDigit(byte) || byte == 91 || byte == 46 {
                            let lexeme = try headerBoundaryLexeme(outputToken: true)
                            let reason = mode == .strict2 && lexeme.kind == "number"
                                ? "Expected id but found number"
                                : "Unexpected token: \(lexeme.display)"
                            throw SPFailure.syntax(reason, propertyStart)
                        }
                        let property = try identifier()
                        if parsingHeaderOperand, let keyword = Self.headerKeyword(property.string) {
                            throw SPFailure.syntax("Unexpected token: \(keyword)", propertyStart)
                        }
                        result = try access(value, key: make(.literal(.string(property))), command: true, limit: remaining)
                    }
                    state = .lookup(result, remaining: remaining, allowBracket: allowBracket, rangeEndpoint: rangeEndpoint)
                case 91 where allowBracket:
                    guard remaining > 1 else { throw LiquidError.limitExceeded("nestingDepth") }
                    guard pending.count < depthLimit else { throw LiquidError.limitExceeded("nestingDepth") }
                    try advance()
                    pending.append(.bracket(base: value, remaining: remaining, allowBracket: allowBracket, rangeEndpoint: rangeEndpoint))
                    state = .start(remaining: remaining - 1, rangeEndpoint: false)
                default:
                    state = .completed(value)
                }
            case let .completed(value):
                guard let continuation = pending.popLast() else { return value }
                switch continuation {
                case let .bracket(base, remaining, allowBracket, rangeEndpoint):
                    guard cursor.current == 93 else {
                        // The retained lax output parser permits a missing
                        // terminal close only on a bare root. Native output
                        // may discharge consecutive bare continuations, but
                        // a named or range continuation cannot inherit this
                        // permission. Historical probes retain one close.
                        if mode == .lax, let start = terminalBareBracketStart,
                           cursor.current == nil, (pending.isEmpty || nativeOutputGrammar),
                           case .variable(let root) = base.expression, root.string.isEmpty {
                            let result: Term
                            if case .literal(.string) = value.expression {
                                result = try access(base, key: value, command: false, limit: remaining)
                            } else {
                                result = value
                            }
                            try Task.checkCancellation()
                            try budget.step(.validation)
                            if !pending.isEmpty {
                                state = .completed(result)
                                continue
                            }
                            guard let span = cursor.source.span(start, cursor.offset),
                                  cursor.span.contains(span) else { throw SPFailure.invalidOwnership }
                            return Term(result.expression, depth: result.depth,
                                        recovery: SPRecovery(diagnostic: "Recovered terminal bare bracket lookup", span: span))
                        }
                        // Reuse the same typed boundary witness for every
                        // native header, not just output. The enclosing
                        // assembly owns actual delimiter/header provenance.
                        if nativeOwnedGrammar {
                            if let byte = cursor.current, ownedLexicalDiagnostics,
                               definitelyInvalidValueByte(byte) {
                                try rejectOwnedLexical(byte, at: cursor.offset)
                            }
                            try rejectExpectedToken(.rightBracket, includeOtherTokens: true)
                        }
                        let reason = parsingCondition && mode != .lax && cursor.current == nil
                            ? "Expected close_square but found end_of_string" : "Expected closing ']'"
                        throw SPFailure.syntax(reason, cursor.offset)
                    }
                    try advance()
                    let result = try access(base, key: value, command: false, limit: remaining)
                    state = .lookup(result, remaining: remaining, allowBracket: allowBracket, rangeEndpoint: rangeEndpoint)
                case let .rangeStart(remaining):
                    guard cursor.current == 46, try following() == 46 else {
                        if nativeOwnedGrammar, cursor.current == 44 || cursor.current == 124 {
                            if mode == .strict2 { try rejectExpectedToken(.range) }
                            let spelling = cursor.current == 44 ? "," : "|"
                            throw SPFailure.syntax("Unexpected token: \(spelling)", cursor.offset)
                        }
                        throw SPFailure.syntax("Expected range separator '..'", cursor.offset)
                    }
                    try advance()
                    try advance()
                    // Ruby lax accepts the third dot in a parenthesized
                    // range. It is not a new value or lookup.
                    if mode == .lax, nativeOwnedGrammar, cursor.current == 46 { try advance() }
                    pending.append(.rangeEnd(start: value))
                    state = .start(remaining: remaining - 1, rangeEndpoint: true)
                case let .rangeEnd(start):
                    guard cursor.current == 41 else {
                        if nativeOwnedGrammar, mode == .strict2, cursor.current == nil {
                            try rejectExpectedToken(.rightParen)
                        }
                        let reason = parsingCondition && mode != .lax && cursor.current == nil
                            ? "Expected close_round but found end_of_string" : "Expected closing ')'"
                        throw SPFailure.syntax(reason, cursor.offset)
                    }
                    try advance()
                    try skipSpace()
                    try budget.step(.validation)
                    try budget.step(.expression)
                    state = .completed(Term(.range(start: start.expression, end: value.expression), depth: 1 + max(start.depth, value.depth)))
                }
            }
        }
    }

    // Capture only the token at an already failed required-token boundary.
    // The enclosing frame selects the actual original diagnostic extent.
    private mutating func rejectExpectedToken(_ expected: TokenType,
                                              includeOtherTokens: Bool = false) throws -> Never {
        let start = cursor.offset
        guard let point = cursor.source.span(start, start)?.start else { throw SPFailure.invalidOwnership }
        let got: TokenType
        switch cursor.current {
        case nil: got = nativeOutputGrammar ? .variableEnd : .tagEnd
        case 124: got = .filter
        case 44: got = .comma
        case 41: got = .rightParen
        case 93: got = .rightBracket
        case 91: got = .leftBracket
        case 40: got = .leftParen
        case 58: got = .colon
        case 46: got = try following() == 46 ? .range : .dot
        case 63: got = .question
        case 61: got = .equals
        case let byte? where includeOtherTokens && (byte == 39 || byte == 34):
            let token = try quoted(delimiter: byte)
            guard case .literal(.string(let value)) = token.expression else { throw SPFailure.invalidOwnership }
            got = .string(value)
        case let byte? where includeOtherTokens && identifierStart(byte):
            got = .identifier(try identifier(header: !nativeOutputGrammar))
        default:
            throw SPFailure.syntax("Expected \(expected)", start)
        }
        try budget.step(.expression)
        throw SPExpectedOutputToken(expected: expected, got: got, point: point)
    }

    // The closed vocabulary is owned by LiquidSystemProperty, not by a
    // duplicate parser table. Lexical admission consumes the whole bounded
    // identifier-continue run before checking its exact spelling. Do not
    // accept a known prefix of an unknown longer property.
    private mutating func systemAccess(_ base: Term, afterDot: Int, limit: Int) throws -> Term {
        let start = cursor.offset
        guard extensionProfile == .closedSystemV1, start == afterDot,
              cursor.current == 36 else {
            try rejectOwnedLexical(36, at: start)
        }
        try advance()
        let nameStart = cursor.offset
        while let byte = cursor.current, identifierStart(byte) || isDigit(byte) {
            try advance()
        }
        guard cursor.offset > nameStart else {
            try rejectOwnedLexical(36, at: start)
        }
        let name = cursor.source.value(nameStart..<cursor.offset)
        guard let property = LiquidSystemProperty(rawValue: name.string) else {
            throw SPFailure.syntax("Unsupported feature: Unknown system property", start)
        }
        switch base.expression {
        case .variable, .access, .systemAccess: break
        default:
            throw SPFailure.syntax("System property requires a lookup base", start)
        }
        try budget.step(.validation)
        let depth = base.depth + 1
        guard depth <= limit else { throw LiquidError.limitExceeded("nestingDepth") }
        try budget.step(.expression)
        return Term(.systemAccess(expr: base.expression, property: property), depth: depth)
    }

    private mutating func access(_ base: Term, key: Term, command: Bool, limit: Int) throws -> Term {
        try budget.step(.validation)
        let depth = 1 + max(base.depth, key.depth)
        guard depth <= limit else { throw LiquidError.limitExceeded("nestingDepth") }
        try budget.step(.expression)
        return Term(.access(expr: base.expression, key: key.expression, command: command), depth: depth)
    }

    private mutating func make(_ expression: LiquidExpression) throws -> Term {
        try budget.step(.expression)
        return Term(expression)
    }

    private func literal(named name: InlineString) -> Value? {
        switch name.string {
        case "true": .boolean(true)
        case "false": .boolean(false)
        case "nil", "null": .null
        case "empty": .special(.empty)
        case "blank": .special(.blank)
        default: nil
        }
    }

    private mutating func quoted(delimiter: UInt8) throws -> Term {
        try budget.step(.expression) // Quoted token.
        let opening = cursor.offset
        try advance()
        let start = cursor.offset
        while let byte = cursor.current, byte != delimiter { try advance() }
        guard cursor.current != nil else { throw SPFailure.syntax("Unclosed literal", opening) }
        let value = cursor.source.value(start..<cursor.offset)
        try advance()
        return try make(.literal(.string(value)))
    }

    private mutating func number(headerFragment: Bool = false) throws -> Term {
        try budget.step(.expression) // Numeric token.
        let start = cursor.offset
        let negative = cursor.current == 45
        if negative { try advance() }

        // Accumulate toward Int64.min so the signed minimum remains representable.
        var integer: Int64 = 0
        var overflow = false
        var whole: Double = 0
        while let byte = cursor.current, isDigit(byte) {
            let digit = Int64(byte - 48)
            if !overflow {
                let (shifted, productOverflow) = integer.multipliedReportingOverflow(by: 10)
                let (next, digitOverflow) = shifted.subtractingReportingOverflow(digit)
                overflow = productOverflow || digitOverflow
                integer = next
            }
            whole = whole * 10 + Double(digit)
            try advance()
        }
        if headerFragment, mode == .lax, cursor.current == 46, try following() == 46 {
            while let byte = cursor.current, byte == 46 || isDigit(byte) { try advance() }
            guard whole.isFinite else { throw SPFailure.syntax("Non-finite decimal literal", start) }
            return try make(.literal(.number(negative ? -whole : whole, isFloat: true)))
        }
        let hasDecimal: Bool
        if cursor.current == 46 {
            hasDecimal = headerFragment ? (try following() != 46) : (try nextIsDigit())
        } else { hasDecimal = false }
        guard hasDecimal else {
            guard !overflow, negative || integer != Int64.min else {
                throw SPFailure.syntax("Integer literal outside the 64-bit integer domain", start)
            }
            return try make(.literal(.integer(negative ? integer : -integer)))
        }
        try advance()
        var fraction: Double = 0
        var divisor: Double = 1
        while let byte = cursor.current, isDigit(byte) {
            fraction = fraction * 10 + Double(byte - 48)
            divisor *= 10
            try advance()
        }
        let magnitude = whole + fraction / divisor
        guard magnitude.isFinite else { throw SPFailure.syntax("Non-finite decimal literal", start) }
        return try make(.literal(.number(negative ? -magnitude : magnitude, isFloat: true)))
    }

    // Emit the existing typed lexical error only from a route that retains
    // an original owner for presentation. Historical readers keep their
    // existing reason-only syntax envelope.
    private mutating func rejectOwnedLexical(_ byte: UInt8, at offset: Int) throws -> Never {
        try budget.step(.expression)
        guard cursor.span.range.contains(offset), cursor.source.bytes[offset] == byte else {
            throw SPFailure.invalidOwnership
        }
        let character = Character(UnicodeScalar(byte))
        if ownedLexicalDiagnostics {
            throw LexerError.unexpectedCharacter(character, position: offset)
        }
        throw SPFailure.syntax("Unexpected character \(character)", offset)
    }

    // Every successful filter-name read uses the shared bounded scanner.
    // The historical non-identifier rejection path cannot admit a name.
    private mutating func filterName() throws -> InlineString {
        let start = cursor.offset
        guard let first = cursor.current, identifierStart(first) else {
            if nativeOutputGrammar, let byte = cursor.current,
               isDigit(byte) || byte == 34 || byte == 39 {
                let lexeme = try headerBoundaryLexeme(outputToken: true)
                try skipSpace()
                if let kind = lexeme.kind, kind == "number" || kind == "string",
                   try cursor.current == nil || simpleRejectionFilterTail(from: cursor.offset) {
                    let reason = mode == .strict2
                        ? "Expected id but found \(kind)"
                        : "Unexpected token: \(lexeme.display)"
                    throw SPFailure.syntax(reason, start)
                }
                // Reject at the original name position; do not retry an
                // identifier at a later offset or grant a subsequent filter.
                throw SPFailure.unsupported("identifier or primary outside slice", start)
            }
            return try identifier(predicate: false)
        }
        let bytes = cursor.source.bytes[start..<cursor.span.end.offset]
        guard let prefix = try SOFilterNameGrammar.scan(bytes, charge: {
            try budget.step(.expression)
        }) else { throw SPFailure.invalidOwnership }
        let next = start + prefix.byteCount
        guard let extent = cursor.source.span(start, next),
              cursor.span.contains(extent) else { throw SPFailure.invalidOwnership }
        try cursor.advance(to: next)
        try budget.step(.expression) // Identifier token.
        if let keyword = prefix.reservedKeyword {
            throw SPFailure.syntax("Unexpected token: \(keyword)", start)
        }
        return cursor.source.value(start..<next)
    }

    private mutating func identifier(predicate: Bool = true, header: Bool = false) throws -> InlineString {
        let start = cursor.offset
        if cursor.current == 36 { try rejectOwnedLexical(36, at: start) }
        guard let first = cursor.current, identifierStart(first) else {
            if parsingCondition, mode != .lax {
                let found: String?
                if cursor.current == nil { found = "end_of_string" }
                else if cursor.current.map(isDigit) == true { found = "number" }
                else if cursor.current == 34 || cursor.current == 39 { found = "string" }
                else { found = nil }
                if let found { throw SPFailure.syntax("Expected id but found \(found)", start) }
            }
            if nativeOwnedGrammar {
                if let byte = cursor.current, ownedLexicalDiagnostics, definitelyInvalidValueByte(byte) {
                    try rejectOwnedLexical(byte, at: start)
                }
                let lexeme = try headerBoundaryLexeme(outputToken: nativeOutputGrammar)
                if mode == .strict2, let kind = lexeme.kind,
                   ["number", "string", "end_of_string"].contains(kind) {
                    throw SPFailure.syntax("Expected id but found \(kind)", start)
                }
                throw SPFailure.syntax("Unexpected token: \(lexeme.display)", start)
            }
            throw SPFailure.unsupported("identifier or primary outside slice", start)
        }
        while let byte = cursor.current {
            if byte == 45 && (header || parsingHeaderOperand) {
                guard let next = try following(), identifierStart(next) else { break }
            } else {
                guard identifierStart(byte) || isDigit(byte) || byte == 45 else { break }
            }
            try advance()
        }
        if predicate, cursor.current == 63 { try advance() }
        try budget.step(.expression) // Identifier token.
        return cursor.source.value(start..<cursor.offset)
    }

    private mutating func following() throws -> UInt8? {
        try budget.step(.expression)
        let end = cursor.span.end.offset
        return end - cursor.offset > 1 ? cursor.source.bytes[cursor.offset + 1] : nil
    }

    private mutating func nextIsDigit() throws -> Bool { try following().map(isDigit) == true }
    private func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

    private mutating func skipSpace() throws {
        while let byte = cursor.current {
            if isASCIISpace(byte) {
                try advance()
            } else if partialAttributeJunk && byte == 126 {
                try advance()
            } else if partialAttributeJunk && byte == 33 {
                guard try following() != 61 else { break }
                try advance()
            } else {
                break
            }
        }
    }

    private mutating func advance() throws {
        try budget.step(.expression)
        try cursor.advance()
    }
}
