// SPDX-License-Identifier: Apache-2.0
// Experimental grammar over the body of a validated executable frame.

struct SPExpressionReader {
    private var cursor: SPBoundedCursor
    private let mode: LiquidSyntaxMode
    private let depthLimit: Int
    private(set) var budget: SPBudget

    init(source: SPSourceBuffer, span: SPSourceSpan, mode: LiquidSyntaxMode,
         depthLimit: Int, budget: SPBudget) throws {
        cursor = try source.cursor(in: span)
        self.mode = mode
        self.depthLimit = depthLimit
        self.budget = budget
    }

    private struct Term {
        let expression: LiquidExpression
        let depth: Int

        init(_ expression: LiquidExpression, depth: Int = 1) {
            self.expression = expression
            self.depth = depth
        }
    }

    // Keep the SP01.1 positional pipeline until SP02.2 migrates its policies.
    mutating func expression() throws -> LiquidExpression {
        let base = try primary(remaining: depthLimit).expression
        var filters: [Filter] = []
        while let byte = cursor.current {
            guard byte == 124 else { throw SPFailure.unsupported("expression suffix", cursor.offset) }
            try advance()
            try skipSpace()
            let name = try identifier(predicate: false)
            try skipSpace()
            var args: [LiquidExpression] = []
            if cursor.current == 58 {
                repeat {
                    try advance()
                    args.append(try primary(remaining: depthLimit).expression)
                } while cursor.current == 44
            }
            try budget.step(.expression)
            filters.append(Filter(name: name, arguments: args))
        }
        guard !filters.isEmpty else { return base }
        try budget.step(.expression)
        return .filtered(expr: base, filters: filters)
    }

    private mutating func primary(remaining: Int) throws -> Term {
        guard remaining > 0 else { throw LiquidError.limitExceeded("nestingDepth") }
        try skipSpace()
        let start = cursor.offset
        guard let first = cursor.current else { throw SPFailure.syntax("Expected expression", start) }
        let signedNumber = first == 45 ? try nextIsDigit() : false
        if isDigit(first) || signedNumber {
            let value = try number()
            try skipSpace()
            return value
        }
        if first == 39 || first == 34 {
            let value = try quoted(delimiter: first)
            // Preserve the existing explicitly framed quoted-value dot path.
            return try lookups(from: value, remaining: remaining, allowBracket: false)
        }
        if first == 91 {
            if mode == .strict2 {
                throw SPFailure.syntax("Bare bracket access is not allowed. Use self['...'] instead", start)
            }
            return try lookups(from: make(.variable(InlineString(""))), remaining: remaining)
        }
        if first == 93 { throw SPFailure.syntax("Expected expression", start) }
        let name = try identifier()
        try skipSpace()
        if cursor.current != 46 && cursor.current != 91, let literal = literal(named: name) {
            return try make(.literal(literal))
        }
        return try lookups(from: make(.variable(name)), remaining: remaining)
    }

    private mutating func lookups(from root: Term, remaining: Int, allowBracket: Bool = true) throws -> Term {
        var value = root
        try skipSpace()
        while let marker = cursor.current {
            switch marker {
            case 46:
                try advance()
                try skipSpace()
                let property = try identifier()
                value = try access(value, key: make(.literal(.string(property))), command: true, limit: remaining)
            case 91 where allowBracket:
                let opening = cursor.offset
                guard remaining > 1 else { throw LiquidError.limitExceeded("nestingDepth") }
                try advance()
                let key = try primary(remaining: remaining - 1)
                guard cursor.current == 93 else {
                    throw SPFailure.syntax("Expected closing ']'", cursor.offset)
                }
                if case .literal(.string(let text)) = key.expression, text.isEmpty {
                    // The existing static-path fast path loses an empty path component.
                    throw SPFailure.unsupported("empty literal lookup key", opening)
                }
                try advance()
                value = try access(value, key: key, command: false, limit: remaining)
            default:
                return value
            }
            try skipSpace()
        }
        return value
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

    private mutating func number() throws -> Term {
        try budget.step(.expression) // Numeric token.
        let start = cursor.offset
        let negative = cursor.current == 45
        if negative { try advance() }

        // Accumulate toward Int.min so the signed minimum remains representable.
        var integer = 0
        var overflow = false
        var whole: Double = 0
        while let byte = cursor.current, isDigit(byte) {
            let digit = Int(byte - 48)
            if !overflow {
                let (shifted, productOverflow) = integer.multipliedReportingOverflow(by: 10)
                let (next, digitOverflow) = shifted.subtractingReportingOverflow(digit)
                overflow = productOverflow || digitOverflow
                integer = next
            }
            whole = whole * 10 + Double(digit)
            try advance()
        }
        guard cursor.current == 46, try nextIsDigit() else {
            guard !overflow, negative || integer != Int.min else {
                throw SPFailure.syntax("Integer literal outside Swift Int domain", start)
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

    private mutating func identifier(predicate: Bool = true) throws -> InlineString {
        let start = cursor.offset
        guard let first = cursor.current, identifierStart(first) else {
            throw SPFailure.unsupported("identifier or primary outside slice", start)
        }
        while let byte = cursor.current {
            let internalDash = byte == 45 ? (try following()).map(identifierStart) == true : false
            guard identifierStart(byte) || isDigit(byte) || internalDash else { break }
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
        while let byte = cursor.current, isASCIISpace(byte) { try advance() }
    }

    private mutating func advance() throws {
        try budget.step(.expression)
        try cursor.advance()
    }
}
