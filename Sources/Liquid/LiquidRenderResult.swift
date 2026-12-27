// SPDX-License-Identifier: Apache-2.0

/// A runtime failure recovered by an explicitly diagnostic render operation.
@_spi(LiquidTools) public struct LiquidDiagnostic: Sendable, Equatable {
    /// The underlying runtime error without rendered decoration.
    public let message: String
    /// The template line when available.
    public let line: Int?
    /// The partial name when the failure occurred in a supplied partial.
    public let templateName: String?
    internal init(message: String, line: Int?, templateName: String? = nil) {
        self.message = message; self.line = line; self.templateName = templateName
    }
}

/// A Liquid runtime failure reported by an explicitly source-aware raising render.
@_spi(LiquidTools) public struct LiquidRenderFailure: Error, Sendable {
    /// The first failing operation and its source location when available.
    public let diagnostic: LiquidDiagnostic
    internal init(diagnostic: LiquidDiagnostic) { self.diagnostic = diagnostic }
}

/// Rendered output and all recovered errors, in encounter order.
@_spi(LiquidTools) public struct LiquidRenderResult: Sendable {
    /// Complete output, including error text where the language emits it.
    public let output: String
    /// Recovered runtime failures. A nonempty collection is not an error-free render.
    public let diagnostics: [LiquidDiagnostic]
    internal let reportIssues: [LiquidIssue]
    /// Set only when a report render had observers; boxed so plain renders
    /// carry one nil reference instead of the observer results.
    internal let observed: ObservedRender?
    internal var origins: LiquidOriginMap? { observed?.origins }
    internal var reads: LiquidReadSet? { observed?.reads }
    internal var parts: [LiquidPart]? { observed?.parts }
    internal var outputByteCount: Int { observed?.outputByteCount ?? output.utf8.count }
    internal init(output: String, diagnostics: [LiquidDiagnostic], reportIssues: [LiquidIssue] = [],
                  observed: ObservedRender? = nil) {
        self.output = output; self.diagnostics = diagnostics; self.reportIssues = reportIssues; self.observed = observed
    }
}

/// What observers of one report render produced.
internal final class ObservedRender: Sendable {
    let origins: LiquidOriginMap?
    let reads: LiquidReadSet?
    let parts: [LiquidPart]?
    let outputByteCount: Int
    init(origins: LiquidOriginMap?, reads: LiquidReadSet?, parts: [LiquidPart]? = nil, outputByteCount: Int) {
        self.origins = origins; self.reads = reads; self.parts = parts; self.outputByteCount = outputByteCount
    }
}
