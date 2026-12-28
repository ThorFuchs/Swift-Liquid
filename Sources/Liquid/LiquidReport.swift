// SPDX-License-Identifier: Apache-2.0

/// Selects exactly one partial preparation and name-resolution policy.
@nonexhaustive public enum LiquidComposition: Sendable {
    /// No partials are supplied.
    case none
    /// Immutable parsed partials using the existing dictionary lookup policy.
    case parsed([String: LiquidTemplate])
    /// Sources are admitted together and a selected source is parsed on first use.
    case lazySources([String: String], resolver: LiquidTemplateNameResolver?)
    /// The exact-name registry is fully prepared before rendering starts.
    case exactRegistry(LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax)
}

/// Determines whether eligible Liquid runtime failures are recovered.
@nonexhaustive public enum LiquidExecutionPolicy: Sendable {
    /// Stop at the first Liquid failure.
    case fail
    /// Recover eligible failures and return explicit diagnostics.
    case recover
}

/// Invocation-owned composition, host, recovery and measurement choices.
public struct LiquidReportOptions: Sendable {
    /// The single selected partial-composition policy.
    public let composition: LiquidComposition
    /// Explicitly registered root host capabilities.
    public let hostObjects: [LiquidHostObject]
    /// The requested runtime recovery policy.
    public let policy: LiquidExecutionPolicy
    /// Whether successful execution returns metrics.
    public let collectMetrics: Bool
    /// Output-origin recording, when requested; nil renders exactly as before.
    public let recordOrigins: LiquidOriginRecording?
    /// Read-set recording, when requested; nil renders exactly as before.
    public let recordReads: LiquidReadRecording?
    /// Part recording (`parts` profile), when requested; nil renders exactly as before.
    public let recordParts: LiquidPartRecording?
    /// Creates a report request using one partial policy.
    /// - Parameters:
    ///   - composition: Explicit partial inputs and preparation policy.
    ///   - hostObjects: Registered host roots; exact registries reject nonempty roots.
    ///   - policy: Throw or explicitly recover eligible runtime failures.
    ///   - collectMetrics: Collect successful invocation observations when true.
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false) {
        self.composition = composition; self.hostObjects = hostObjects
        self.policy = policy; self.collectMetrics = collectMetrics
        self.recordOrigins = nil
        self.recordReads = nil
        self.recordParts = nil
    }

    /// Creates a report request that also records output origins, and
    /// optionally a read set.
    /// - Parameters:
    ///   - composition: Explicit partial inputs and preparation policy.
    ///   - hostObjects: Registered host roots; exact registries reject nonempty roots.
    ///   - policy: Throw or explicitly recover eligible runtime failures.
    ///   - collectMetrics: Collect successful invocation observations when true.
    ///   - recordOrigins: Origin-recording bounds; the report then carries ``LiquidRenderReport/origins``.
    ///   - recordReads: Read-set bounds; the report then carries ``LiquidRenderReport/reads``.
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false,
                recordOrigins: LiquidOriginRecording?,
                recordReads: LiquidReadRecording? = nil) {
        self.composition = composition; self.hostObjects = hostObjects
        self.policy = policy; self.collectMetrics = collectMetrics
        self.recordOrigins = recordOrigins
        self.recordReads = recordReads
        self.recordParts = nil
    }

    /// Creates a report request that records a read set.
    /// - Parameters:
    ///   - composition: Explicit partial inputs and preparation policy.
    ///   - hostObjects: Registered host roots; exact registries reject nonempty roots.
    ///   - policy: Throw or explicitly recover eligible runtime failures.
    ///   - collectMetrics: Collect successful invocation observations when true.
    ///   - recordReads: Read-set bounds; the report then carries ``LiquidRenderReport/reads``.
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false,
                recordReads: LiquidReadRecording) {
        self.init(composition: composition, hostObjects: hostObjects, policy: policy, collectMetrics: collectMetrics,
                  recordOrigins: nil, recordReads: recordReads)
    }

    /// Creates a report request that records the parts of the output, and
    /// optionally origins and a read set.
    /// - Parameters:
    ///   - composition: Explicit partial inputs and preparation policy.
    ///   - hostObjects: Registered host roots; exact registries reject nonempty roots.
    ///   - policy: Throw or explicitly recover eligible runtime failures.
    ///   - collectMetrics: Collect successful invocation observations when true.
    ///   - recordOrigins: Origin-recording bounds; the report then carries ``LiquidRenderReport/origins``.
    ///   - recordReads: Read-set bounds; the report then carries ``LiquidRenderReport/reads``.
    ///   - recordParts: Part-recording bounds; the report then carries ``LiquidRenderReport/parts``.
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false,
                recordOrigins: LiquidOriginRecording? = nil,
                recordReads: LiquidReadRecording? = nil,
                recordParts: LiquidPartRecording) {
        self.composition = composition; self.hostObjects = hostObjects
        self.policy = policy; self.collectMetrics = collectMetrics
        self.recordOrigins = recordOrigins
        self.recordReads = recordReads
        self.recordParts = recordParts
    }
}

/// Stable identifiers for Liquid report failures and recovered diagnostics.
@nonexhaustive public enum LiquidDiagnosticCode: String, Sendable {
    /// Source does not satisfy the selected syntax policy.
    case syntax = "liquid.syntax"
    /// A Liquid runtime operation failed.
    case runtime = "liquid.runtime"
    /// A value is outside the supported domain.
    case invalidValue = "liquid.invalid_value"
    /// An execution configuration is incompatible or invalid.
    case invalidConfiguration = "liquid.invalid_configuration"
    /// An admitted resource capacity was exhausted.
    case limitExceeded = "liquid.limit_exceeded"
    /// A host explicitly reported a recoverable failure.
    case recoverableHost = "liquid.recoverable_host"
    /// A JSON input could not be read or a value could not be admitted (5.0).
    case invalidJSON = "liquid.invalid_json"
    /// A selected system property was unavailable (5.0).
    case systemUnavailable = "liquid.system_unavailable"
    /// Template contract (5.0): an `@param` or `@slot` line cannot be read.
    case contractMalformedParameter = "liquid.contract.malformed_parameter"
    /// Template contract (5.0): a parameter or slot is declared twice.
    case contractDuplicateParameter = "liquid.contract.duplicate_parameter"
    /// Template contract (5.0): a parameter type is malformed or names no known schema.
    case contractInvalidType = "liquid.contract.invalid_type"
    /// Template contract (5.0): a default value does not match the declared type.
    case contractInvalidDefault = "liquid.contract.invalid_default"
    /// Template contract (5.0): a second `doc` block declares nothing.
    case contractDuplicateDoc = "liquid.contract.duplicate_doc"
    /// Template contract (5.0): a declared parameter is never read.
    case contractUnusedParameter = "liquid.contract.unused_parameter"
    /// Template contract (5.0): a `render` call lacks a required argument.
    case contractMissingArgument = "liquid.contract.missing_argument"
    /// Template contract (5.0): a `render` argument is not declared by the partial.
    case contractUnrecognizedArgument = "liquid.contract.unrecognized_argument"
    /// Template contract (5.0): a `render` argument does not match the declared type.
    case contractArgumentType = "liquid.contract.argument_type"
    /// Template contract (5.0): a `render` argument is passed twice.
    case contractDuplicateArgument = "liquid.contract.duplicate_argument"
    /// Template contract (5.0): an input is read that is neither declared nor global.
    case contractUndeclaredInput = "liquid.contract.undeclared_input"
    /// Template contract (5.0): a field is not in the parameter's schema.
    case contractUnknownField = "liquid.contract.unknown_field"
    /// Template contract (5.0): a use does not fit the declared type.
    case contractTypeMisuse = "liquid.contract.type_misuse"
    /// Template contract (5.0): a `layout` or `embed` call fills a block the called template does not declare.
    case contractUnknownSlot = "liquid.contract.unknown_slot"
    /// Template contract (5.0): a `part` tag names a part that is not declared with `@part`.
    case contractUndeclaredPart = "liquid.contract.undeclared_part"
    /// Template contract (5.0): a declared `@part` is never produced.
    case contractUnusedPart = "liquid.contract.unused_part"
}

/// The operation stage in which a known failure occurred.
@nonexhaustive public enum LiquidOperationPhase: String, Sendable {
    /// Inputs or configuration were being admitted.
    case admission
    /// Source was being parsed or validated.
    case compilation
    /// An admitted template was being evaluated.
    case rendering
    /// An inspection operation was being performed.
    case inspection
}

/// The verified relationship of an issue to original UTF-8 source bytes.
@nonexhaustive public enum LiquidSourceExtent: Sendable, Equatable {
    /// The exact offending half-open byte range.
    case exact(startUTF8: Int, endUTF8: Int)
    /// A containing construct's half-open byte range.
    case containing(startUTF8: Int, endUTF8: Int)
    /// A verified original byte offset without an exact range.
    case point(utf8Offset: Int)
    /// An original-source extent is not established.
    case unavailable
}

/// An invocation-scoped original source identity.
@nonexhaustive public enum LiquidSourceID: Sendable, Equatable {
    /// The root template.
    case root
    /// The selected partial, retaining its exact UTF-8 spelling.
    case partial(String)
}

/// A verified original-source identity and any available coordinates.
public struct LiquidSourceLocation: Sendable, Equatable {
    /// The source to which the location belongs.
    public let sourceID: LiquidSourceID
    /// The extent and its precision, or unavailable.
    public let extent: LiquidSourceExtent
    /// One-based LF line when established.
    public let line: Int?
    /// One-based Unicode-scalar column when established.
    public let column: Int?
}

/// A logical resource whose capacity may be reported by an operation.
@nonexhaustive public enum LiquidResource: Sendable, Equatable {
    /// Source UTF-8 bytes.
    case sourceBytes
    /// Output UTF-8 bytes.
    case outputBytes
    /// Loop iteration count.
    case loopIterations
    /// Syntax or value nesting depth.
    case nestingDepth
    /// Active evaluator depth.
    case renderingDepth
    /// Evaluator work steps.
    case renderSteps
    /// Admitted value visits.
    case contextValues
    /// Exact registry entry count.
    case registryEntries
    /// Exact registry aggregate name bytes.
    case registryNameBytes
    /// Exact registry per-name byte capacity.
    case registryNameLength
    /// Dependency inspection template count.
    case dependencyTemplates
    /// Dependency inspection name bytes.
    case dependencyNameBytes
    /// Another explicitly identified resource.
    case other(String)
}

/// A known Liquid failure or explicitly recovered host failure.
public struct LiquidIssue: Sendable {
    /// Stable machine-readable diagnostic identity.
    public let code: LiquidDiagnosticCode
    /// Operation stage where the failure occurred.
    public let phase: LiquidOperationPhase
    /// Human-readable description, which may contain application-provided text.
    public let message: String
    /// Verified original-source coordinates, when established.
    public let source: LiquidSourceLocation?
    /// Established resource identity, when applicable.
    public let resource: LiquidResource?
    /// The RFC 6901 JSON Pointer of a rejected JSON input value, when known.
    /// Set only by ``Swift/Error/liquidIssue`` for a JSON input error.
    public internal(set) var jsonPointer: String? = nil
    /// Bytes an output sink had received before a terminal failure; 0 otherwise.
    /// Set only by ``Swift/Error/liquidIssue`` for a report failure.
    public internal(set) var bytesWritten: Int = 0
}

/// The former report failure type, now ``LiquidError`` (#99).
@available(*, deprecated, renamed: "LiquidError", message: "5.0 reports known failures as LiquidError")
public typealias LiquidOperationFailure = LiquidError

/// Complete output, recovered diagnostics and optional successful metrics.
public struct LiquidRenderReport: Sendable {
    /// Complete rendered output, including mode-specific recovered error text.
    public let output: String
    /// Eligible recovered errors, in encounter order.
    public let diagnostics: [LiquidIssue]
    /// Measurements when explicitly requested; absent otherwise.
    public let metrics: LiquidRenderMetrics?
    /// Output origins when ``LiquidReportOptions/recordOrigins`` was set; absent otherwise.
    public let origins: LiquidOriginMap?
    /// UTF-8 bytes of the output: of `output`, or written to the sink when the
    /// report was rendered into one (then `output` is empty).
    public let outputByteCount: Int
    /// What the render read when ``LiquidReportOptions/recordReads`` was set; absent otherwise.
    public let reads: LiquidReadSet?
    /// The parts of the output, in output order, when ``LiquidReportOptions/recordParts``
    /// was set; absent otherwise. See ``LiquidExtensionProfile/parts``.
    public let parts: [LiquidPart]?
    /// True when at least one error was recovered.
    public var hasErrors: Bool { !diagnostics.isEmpty }
}

// Eligibility for source projection at an already established compilation
// boundary. The error value alone does NOT prove that a compiler produced it:
// a foreign callback can throw the same public LiquidError.
extension LiquidError {
    package var supportsCompilationSourceProjection: Bool {
        code == .syntax || (code == .limitExceeded && message == "parseWork")
    }
}

// Historical internal type name retained. Only constructed at the source parse
// that knows the actual stored partial key; now also carries native parseWork.
internal struct ReportPartialSyntaxFailure: Error {
    let name: String
    let error: LiquidError

    var projectedIssue: LiquidIssue? {
        guard error.supportsCompilationSourceProjection,
              let issue = reportKnownIssue(error, phase: .compilation) else { return nil }
        let source = LiquidSourceLocation(sourceID: .partial(name), extent: .unavailable,
                                          line: nil, column: nil)
        return .init(code: issue.code, phase: issue.phase, message: issue.message,
                     source: source, resource: issue.resource)
    }
}

// A callback may throw a public LiquidError itself. Preserve its origin until
// the report boundary so its dynamic type cannot be mistaken for engine work.
internal struct ForeignCallbackFailure: Error {
    let underlying: any Error
}

internal func reportKnownIssue(_ error: any Error, phase: LiquidOperationPhase) -> LiquidIssue? {
    if let error = error as? LiquidError {
        // Parser lines alone do not identify a verified original source for every
        // partial path, so only an established `source` is projected.
        let projected = error.issue
        var issue = LiquidIssue(code: projected.code, phase: error.code == .syntax ? .compilation : phase,
                                message: projected.message, source: projected.source, resource: projected.resource)
        issue.jsonPointer = error.jsonPointer
        issue.bytesWritten = error.bytesWritten
        return issue
    }
    if let error = error as? LiquidTemplateRegistry.AdmissionError {
        switch error {
        case .invalidLimits:
            return .init(code: .invalidConfiguration, phase: phase, message: "Invalid registry limits", source: nil, resource: nil)
        case .duplicateName:
            return .init(code: .invalidConfiguration, phase: phase, message: "Duplicate registry name", source: nil, resource: nil)
        case .limitExceeded(let capacity):
            let resource: LiquidResource
            switch capacity {
            case .entryCount: resource = .registryEntries
            case .totalNameUTF8Bytes: resource = .registryNameBytes
            case .nameUTF8Bytes: resource = .registryNameLength
            }
            return .init(code: .limitExceeded, phase: phase, message: "Registry capacity exceeded", source: nil, resource: resource)
        }
    }
    return nil
}
