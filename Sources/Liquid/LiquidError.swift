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
    /// The failure text. For the 4.x-style constructors ``description`` adds a prefix.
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
    /// The UTF-8 byte offset in a JSON input where reading failed, when known.
    public let jsonByteOffset: Int?
    /// The system property of a ``LiquidDiagnosticCode/systemUnavailable`` failure.
    public let systemProperty: LiquidSystemProperty?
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
    // True for the 4.x-style constructors, whose description adds a prefix and whose
    // limit message is the limit name; false for failures built from a report issue.
    package let isLegacyForm: Bool

    // Only Swift-Liquid creates errors with a source, resource, JSON Pointer or byte
    // count, so these fields are never guessed by a callback. Hosts throw the
    // constructors below, ``LiquidFilterFailure`` or ``LiquidHostFailure``.
    package init(code: LiquidDiagnosticCode, phase: LiquidOperationPhase, message: String,
                 source: LiquidSourceLocation? = nil, resource: LiquidResource? = nil,
                 jsonPointer: String? = nil, jsonByteOffset: Int? = nil,
                 systemProperty: LiquidSystemProperty? = nil, bytesWritten: Int = 0,
                 line: Int? = nil, column: Int? = nil, isLegacyForm: Bool = false) {
        self.code = code; self.phase = phase; self.message = message
        self.source = source; self.resource = resource
        self.jsonPointer = jsonPointer; self.jsonByteOffset = jsonByteOffset
        self.systemProperty = systemProperty; self.bytesWritten = bytesWritten
        self.line = line ?? source?.line; self.column = column ?? source?.column
        self.isLegacyForm = isLegacyForm
    }

    // A known report failure; the issue's message is kept exactly.
    package init(issue: LiquidIssue, bytesWritten: Int = 0) {
        self.init(code: issue.code, phase: issue.phase, message: issue.message, source: issue.source,
                  resource: issue.resource, jsonPointer: issue.jsonPointer, bytesWritten: bytesWritten)
    }

    /// The same failure as a ``LiquidIssue``.
    public var issue: LiquidIssue {
        var issue = LiquidIssue(code: code, phase: phase,
                                message: (isLegacyForm && code == .limitExceeded) || code == .invalidJSON
                                    ? description : message,
                                source: source, resource: resource)
        issue.jsonPointer = jsonPointer
        issue.bytesWritten = bytesWritten
        return issue
    }

    /// A human-readable diagnostic.
    public var description: String {
        if code == .invalidJSON {
            if let jsonPointer { return "JSON at \(jsonPointer.isEmpty ? "root" : jsonPointer): \(message)" }
            let offset = jsonByteOffset ?? 0
            if let line, let column { return "JSON at byte \(offset) (line \(line), column \(column)): \(message)" }
            return "JSON at byte \(offset): \(message)"
        }
        guard isLegacyForm else { return message }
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
        LiquidError(code: .syntax, phase: .compilation, message: message, line: line, column: column,
                    isLegacyForm: true)
    }

    /// A completed parse encountered an invalid runtime operation.
    /// - Parameter message: What failed.
    /// - Returns: An error with code ``LiquidDiagnosticCode/runtime``.
    public static func rendering(_ message: String) -> LiquidError {
        LiquidError(code: .runtime, phase: .rendering, message: message, isLegacyForm: true)
    }

    /// A configured operation limit was exceeded.
    /// - Parameter name: The limit's name, such as `sourceBytes`; it also sets ``resource``.
    /// - Returns: An error with code ``LiquidDiagnosticCode/limitExceeded``.
    public static func limitExceeded(_ name: String) -> LiquidError {
        LiquidError(code: .limitExceeded, phase: .rendering, message: name, resource: LiquidResource(limitName: name),
                    isLegacyForm: true)
    }

    /// A context or numeric value is outside the supported value domain.
    /// - Parameter message: What is out of range.
    /// - Returns: An error with code ``LiquidDiagnosticCode/invalidValue``.
    public static func invalidValue(_ message: String) -> LiquidError {
        LiquidError(code: .invalidValue, phase: .rendering, message: message, isLegacyForm: true)
    }
}

extension LiquidError {
    /// A selected system property is unavailable.
    /// - Parameters:
    ///   - property: The property.
    ///   - state: Why it is unavailable.
    /// - Returns: An error with code ``LiquidDiagnosticCode/systemUnavailable`` and ``systemProperty`` set.
    public static func systemUnavailable(property: LiquidSystemProperty,
                                         state: LiquidSystemAvailability) -> LiquidError {
        let reason: String
        switch state {
        case .notAdmitted: reason = "no descriptor or decorated value was admitted"
        case .notRequested: reason = "the representation was not requested"
        case .unavailable(let text): reason = "unavailable: \(text)"
        case .optionalFailure(let text): reason = "optional representation failed: \(text)"
        }
        return LiquidError(code: .systemUnavailable, phase: .rendering,
                           message: "Liquid system value \(property.rawValue): \(reason)", systemProperty: property)
    }

    /// Parsed and requested syntax profiles are incompatible.
    public static var incompatibleProfile: LiquidError {
        LiquidError(code: .invalidConfiguration, phase: .admission,
                    message: "Liquid system value: incompatible syntax profile")
    }

    /// ``LiquidTemplateCache`` has no template with this name, with or without `.liquid`.
    /// - Parameter name: The requested name.
    /// - Returns: An error with code ``LiquidDiagnosticCode/invalidConfiguration``.
    public static func templateNotFound(_ name: String) -> LiquidError {
        LiquidError(code: .invalidConfiguration, phase: .admission, message: "Template not found: \(name)")
    }

    /// Caching another template would exceed the named ``LiquidTemplateCache`` limit.
    /// - Parameter limit: The limit's name, such as `entryCount`.
    /// - Returns: An error with code ``LiquidDiagnosticCode/limitExceeded``.
    public static func templateCacheFull(_ limit: String) -> LiquidError {
        LiquidError(code: .limitExceeded, phase: .admission, message: "Template cache limit exceeded: \(limit)",
                    resource: .other(limit))
    }

    /// A ``LiquidDirectorySource`` path is missing, not a directory, a symbolic link, or cannot be listed.
    /// - Parameter path: The directory path.
    /// - Returns: An error with code ``LiquidDiagnosticCode/invalidConfiguration``.
    public static func unreadableTemplateDirectory(_ path: String) -> LiquidError {
        LiquidError(code: .invalidConfiguration, phase: .admission, message: "Unreadable template directory: \(path)")
    }

    /// A template file is larger than the source's `maximumFileBytes`.
    /// - Parameter name: The template name.
    /// - Returns: An error with code ``LiquidDiagnosticCode/limitExceeded``.
    public static func templateFileTooLarge(_ name: String) -> LiquidError {
        LiquidError(code: .limitExceeded, phase: .admission, message: "Template file too large: \(name)",
                    resource: .sourceBytes)
    }

    /// A template file is not valid UTF-8.
    /// - Parameter name: The template name.
    /// - Returns: An error with code ``LiquidDiagnosticCode/invalidValue``.
    public static func templateFileNotUTF8(_ name: String) -> LiquidError {
        LiquidError(code: .invalidValue, phase: .admission, message: "Template file is not UTF-8: \(name)")
    }

    /// A directory holds more templates than the requested limit.
    /// - Parameter limit: The requested limit.
    /// - Returns: An error with code ``LiquidDiagnosticCode/limitExceeded``.
    public static func tooManyTemplates(_ limit: Int) -> LiquidError {
        LiquidError(code: .limitExceeded, phase: .admission, message: "Too many templates: \(limit)",
                    resource: .other("templates"))
    }

    // A JSON input error; `message` is the bare explanation.
    package static func invalidJSON(message: String, byteOffset: Int, line: Int? = nil, column: Int? = nil,
                                    pointer: String? = nil) -> LiquidError {
        LiquidError(code: .invalidJSON, phase: .admission, message: message, jsonPointer: pointer,
                    jsonByteOffset: byteOffset, line: line, column: column)
    }
}

/// Why an explicitly selected system property is unavailable.
@nonexhaustive public enum LiquidSystemAvailability: Sendable, Equatable {
    /// No descriptor or decorated value was admitted.
    case notAdmitted
    /// The known representation was not requested.
    case notRequested
    /// The known representation was unavailable, with an admitted bounded reason.
    case unavailable(String)
    /// Optional representation preparation failed with an admitted bounded reason.
    case optionalFailure(String)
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
