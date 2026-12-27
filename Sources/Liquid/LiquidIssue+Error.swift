// SPDX-License-Identifier: Apache-2.0

extension Error {
    /// The error as one ``LiquidIssue``, whichever Liquid error type was thrown.
    ///
    /// One way to read every Liquid failure: the report failure, the legacy
    /// `LiquidError` cases, source-aware render failures, JSON input errors,
    /// system-value failures, template source and cache errors, registry
    /// admission errors, and the recoverable filter and host failures. Code
    /// that reads errors through this property keeps working when 5.0 joins
    /// these types into one error type.
    ///
    /// `nil` for cancellation and for errors that Liquid does not define.
    /// A coordinate is set only when the error established it; nothing is guessed.
    public var liquidIssue: LiquidIssue? { liquidIssueProjection(self) }
}

internal func liquidIssueProjection(_ error: any Error) -> LiquidIssue? {
    switch error {
    case is CancellationError:
        return nil
    case let failure as LiquidOperationFailure:
        var issue = failure.issue
        issue.bytesWritten = failure.bytesWritten
        return issue
    case let failure as LiquidRenderFailure:
        let diagnostic = failure.diagnostic
        let source = diagnostic.line.map { line in
            LiquidSourceLocation(sourceID: diagnostic.templateName.map { .partial($0) } ?? .root,
                                 extent: .unavailable, line: line, column: nil)
        }
        return LiquidIssue(code: .runtime, phase: .rendering, message: diagnostic.message,
                           source: source, resource: nil)
    case let failure as LiquidJSONError:
        // A JSON input is not template source: its byte offset stays in the message.
        var issue = LiquidIssue(code: .invalidValue, phase: .admission, message: failure.description,
                                source: nil, resource: nil)
        issue.jsonPointer = failure.pointer
        return issue
    case let failure as LiquidSystemError:
        let phase: LiquidOperationPhase
        switch failure {
        case .unavailable: phase = .rendering
        case .incompatibleProfile: phase = .admission
        }
        return LiquidIssue(code: .invalidConfiguration, phase: phase,
                           message: "Liquid system value: \(failure)", source: nil, resource: nil)
    case let failure as LiquidFilterFailure:
        return LiquidIssue(code: .recoverableHost, phase: .rendering, message: failure.message,
                           source: nil, resource: nil)
    case let failure as LiquidHostFailure:
        return LiquidIssue(code: .recoverableHost, phase: .rendering, message: failure.message,
                           source: nil, resource: nil)
    #if !os(WASI)
    case let failure as LiquidTemplateSourceError:
        switch failure {
        case .unreadableDirectory(let name):
            return LiquidIssue(code: .invalidConfiguration, phase: .admission,
                               message: "Unreadable template directory: \(name)", source: nil, resource: nil)
        case .fileTooLarge(let name):
            return LiquidIssue(code: .limitExceeded, phase: .admission,
                               message: "Template file too large: \(name)", source: nil, resource: .sourceBytes)
        case .invalidUTF8(let name):
            return LiquidIssue(code: .invalidValue, phase: .admission,
                               message: "Template file is not UTF-8: \(name)", source: nil, resource: nil)
        case .tooManyTemplates(let count):
            return LiquidIssue(code: .limitExceeded, phase: .admission,
                               message: "Too many templates: \(count)", source: nil, resource: .other("templates"))
        }
    #endif
    case let failure as LiquidTemplateCacheError:
        switch failure {
        case .notFound(let name):
            return LiquidIssue(code: .invalidConfiguration, phase: .admission,
                               message: "Template not found: \(name)", source: nil, resource: nil)
        case .capacityExceeded(let limit):
            return LiquidIssue(code: .limitExceeded, phase: .admission,
                               message: "Template cache limit exceeded: \(limit)", source: nil,
                               resource: .other(limit))
        }
    case is LiquidSystemDescriptor.AdmissionError, is LiquidSystemPolicyIdentity.AdmissionError,
         is LiquidSystemEnvironment.AdmissionError:
        return LiquidIssue(code: .invalidConfiguration, phase: .admission,
                           message: "Liquid system admission: \(error)", source: nil, resource: nil)
    case is LiquidTemplateRegistry.AdmissionError:
        return reportKnownIssue(error, phase: .admission)
    default:
        // The legacy LiquidError cases; a syntax error is always compilation.
        return reportKnownIssue(error, phase: .rendering)
    }
}
