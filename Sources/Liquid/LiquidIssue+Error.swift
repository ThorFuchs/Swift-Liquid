// SPDX-License-Identifier: Apache-2.0

extension Error {
    /// The error as one ``LiquidIssue``, whichever Liquid error was thrown.
    ///
    /// Since 5.0 every known Liquid failure is a ``LiquidError``, whose
    /// ``LiquidError/issue`` gives the same view. This property also reads the
    /// recoverable ``LiquidFilterFailure`` and ``LiquidHostFailure``, registry
    /// and system admission errors, and works the same on 4.3.
    ///
    /// `nil` for cancellation and for errors that Liquid does not define.
    /// A coordinate is set only when the error established it; nothing is guessed.
    public var liquidIssue: LiquidIssue? { liquidIssueProjection(self) }
}

internal func liquidIssueProjection(_ error: any Error) -> LiquidIssue? {
    switch error {
    case is CancellationError:
        return nil
    case let failure as LiquidError where !failure.isLegacyForm:
        return failure.issue
    case let failure as LiquidRenderFailure:
        let diagnostic = failure.diagnostic
        let source = diagnostic.line.map { line in
            LiquidSourceLocation(sourceID: diagnostic.templateName.map { .partial($0) } ?? .root,
                                 extent: .unavailable, line: line, column: nil)
        }
        return LiquidIssue(code: .runtime, phase: .rendering, message: diagnostic.message,
                           source: source, resource: nil)
    case let failure as LiquidFilterFailure:
        return LiquidIssue(code: .recoverableHost, phase: .rendering, message: failure.message,
                           source: nil, resource: nil)
    case let failure as LiquidHostFailure:
        return LiquidIssue(code: .recoverableHost, phase: .rendering, message: failure.message,
                           source: nil, resource: nil)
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
