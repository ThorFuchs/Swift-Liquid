// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A failure exposed by the Liquid library. Cancellation remains `CancellationError`.
///
/// One error type for every known Liquid failure (5.0, #99). ``code`` says what failed,
/// ``phase`` when, and the optional fields carry only what the failing step established:
/// nothing is guessed. Read it like a ``LiquidIssue``; ``issue`` gives exactly that view.
public struct LiquidError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Stable machine-readable identity of the failure.
    public let code: LiquidDiagnosticCode
    /// The operation stage in which the failure occurred.
    public let phase: LiquidOperationPhase
    /// The failure text, without the prefix that ``description`` adds.
    ///
    /// For ``LiquidDiagnosticCode/limitExceeded`` raised by the engine this is the
    /// name of the exceeded limit, such as `sourceBytes`.
    public let message: String
    /// Verified original-source coordinates, when established.
    public let source: LiquidSourceLocation?
    /// The exhausted resource, when established.
    public let resource: LiquidResource?
    /// The RFC 6901 JSON Pointer of a rejected JSON input value, when known.
    public let jsonPointer: String?
    /// Bytes an output sink had received before the failure; 0 otherwise.
    public let bytesWritten: Int
    /// One-based line reported by the parser, when known.
    ///
    /// Unlike ``source`` it does not say which template the line belongs to: a
    /// partial's syntax error carries its own line, and only ``source`` names the
    /// template once that is verified.
    public let line: Int?
    /// One-based column reported by the parser, when known; see ``line``.
    public let column: Int?

    /// Creates a Liquid error. Hosts usually throw ``LiquidFilterFailure`` or
    /// ``LiquidHostFailure`` instead, which diagnostic rendering recovers.
    /// - Parameters:
    ///   - code: What failed.
    ///   - phase: When it failed.
    ///   - message: The failure text, without a prefix.
    ///   - source: A verified original-source location, or `nil`.
    ///   - resource: The exhausted resource, or `nil`.
    ///   - jsonPointer: The JSON Pointer of a rejected JSON input value, or `nil`.
    ///   - bytesWritten: Bytes an output sink had received before the failure.
    ///   - line: The parser's one-based line; defaults to the line of `source`.
    ///   - column: The parser's one-based column; defaults to the column of `source`.
    public init(code: LiquidDiagnosticCode, phase: LiquidOperationPhase, message: String,
                source: LiquidSourceLocation? = nil, resource: LiquidResource? = nil,
                jsonPointer: String? = nil, bytesWritten: Int = 0,
                line: Int? = nil, column: Int? = nil) {
        self.code = code; self.phase = phase; self.message = message
        self.source = source; self.resource = resource
        self.jsonPointer = jsonPointer; self.bytesWritten = bytesWritten
        self.line = line ?? source?.line; self.column = column ?? source?.column
    }

    /// The same failure as a ``LiquidIssue``.
    public var issue: LiquidIssue {
        var issue = LiquidIssue(code: code, phase: phase,
                                message: code == .limitExceeded ? description : message,
                                source: source, resource: resource)
        issue.jsonPointer = jsonPointer
        issue.bytesWritten = bytesWritten
        return issue
    }

    /// A human-readable diagnostic.
    public var description: String {
        switch code {
        case .syntax:
            if let line, let column { return "Liquid syntax at \(line):\(column): \(message)" }
            return "Liquid syntax: \(message)"
        case .runtime: return "Liquid render: \(message)"
        case .limitExceeded: return "Liquid limit exceeded: \(message)"
        case .invalidValue: return "Invalid Liquid value: \(message)"
        default: return message
        }
    }
}

extension LiquidError {
    /// Invalid template syntax.
    /// - Parameters:
    ///   - message: The parser's message.
    ///   - line: The parser's one-based line, when known.
    ///   - column: The parser's one-based column, when known.
    /// - Returns: An error with code ``LiquidDiagnosticCode/syntax``.
    public static func syntax(message: String, line: Int?, column: Int?) -> LiquidError {
        LiquidError(code: .syntax, phase: .compilation, message: message, line: line, column: column)
    }

    /// A completed parse encountered an invalid runtime operation.
    /// - Parameter message: What failed.
    /// - Returns: An error with code ``LiquidDiagnosticCode/runtime``.
    public static func rendering(_ message: String) -> LiquidError {
        LiquidError(code: .runtime, phase: .rendering, message: message)
    }

    /// A configured operation limit was exceeded.
    /// - Parameter name: The limit's name, such as `sourceBytes`; it also sets ``resource``.
    /// - Returns: An error with code ``LiquidDiagnosticCode/limitExceeded``.
    public static func limitExceeded(_ name: String) -> LiquidError {
        LiquidError(code: .limitExceeded, phase: .rendering, message: name, resource: LiquidResource(limitName: name))
    }

    /// A context or numeric value is outside the supported value domain.
    /// - Parameter message: What is out of range.
    /// - Returns: An error with code ``LiquidDiagnosticCode/invalidValue``.
    public static func invalidValue(_ message: String) -> LiquidError {
        LiquidError(code: .invalidValue, phase: .rendering, message: message)
    }
}

extension LiquidResource {
    // The engine's internal limit names; an unknown name establishes no resource.
    init?(limitName name: String) {
        switch name {
        case "sourceBytes": self = .sourceBytes
        case "outputBytes": self = .outputBytes
        case "loopIterations": self = .loopIterations
        case "renderSteps": self = .renderSteps
        case "parseWork": self = .other("parseWork")
        case "contextValues": self = .contextValues
        case "dependencyTemplates": self = .dependencyTemplates
        case "dependencyNameBytes": self = .dependencyNameBytes
        default: return nil
        }
    }
}

internal func publicError(_ error: Error) -> Error {
    if let error = error as? LexerError {
        if case .invalidDocNesting(let opening) = error {
            return LiquidError.syntax(message: error.message, line: opening.line, column: opening.column)
        }
        if case .invalidInlineComment(let opening) = error {
            return LiquidError.syntax(message: error.message, line: opening.line, column: opening.column)
        }
        if case .unclosedMarkup(_, let opening) = error {
            return LiquidError.syntax(message: error.message, line: opening.line, column: opening.column)
        }
        if case .unclosedShopifyBlock(_, let opening) = error {
            return LiquidError.syntax(message: error.message, line: opening.line, column: opening.column)
        }
        if case .unexpectedCharacter(_, _, .resolved(let origin)?) = error {
            return LiquidError.syntax(message: error.message, line: origin.position.line, column: origin.position.column)
        }
        return LiquidError.syntax(message: error.message, line: nil, column: nil)
    }
    if let error = error as? ParserError {
        return LiquidError.syntax(message: error.message, line: error.sourceLocation?.line, column: error.sourceLocation?.column)
    }
    if let error = error as? RenderError { return LiquidError.rendering(error.message) }
    return error
}
