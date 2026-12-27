// SPDX-License-Identifier: Apache-2.0

/// Selects exactly one partial preparation and name-resolution policy.
@nonexhaustive(warn)
public enum LiquidComposition: Sendable {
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
@nonexhaustive(warn)
public enum LiquidExecutionPolicy: Sendable {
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
@nonexhaustive(warn)
public enum LiquidDiagnosticCode: String, Sendable {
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
}

/// The operation stage in which a known failure occurred.
@nonexhaustive(warn)
public enum LiquidOperationPhase: String, Sendable {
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
@nonexhaustive(warn)
public enum LiquidSourceExtent: Sendable {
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
@nonexhaustive(warn)
public enum LiquidSourceID: Sendable {
    /// The root template.
    case root
    /// The selected partial, retaining its exact UTF-8 spelling.
    case partial(String)
}

/// A verified original-source identity and any available coordinates.
public struct LiquidSourceLocation: Sendable {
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
@nonexhaustive(warn)
public enum LiquidResource: Sendable {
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

/// A known terminal failure from the report API.
public struct LiquidOperationFailure: Error, Sendable {
    /// Structured details of the failure.
    public let issue: LiquidIssue
    /// Bytes an output sink had received before the failure; 0 without a sink.
    /// See ``LiquidOutputSink``.
    public internal(set) var bytesWritten: Int = 0
}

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
        switch self {
        case .syntax, .limitExceeded("parseWork"): return true
        default: return false
        }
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
        switch error {
        case .syntax(let message, _, _):
            // Legacy syntax coordinates do not identify a verified original source
            // for every partial path. API-I02 will project richer provenance.
            return .init(code: .syntax, phase: .compilation, message: message, source: nil, resource: nil)
        case .rendering(let message):
            return .init(code: .runtime, phase: phase, message: message, source: nil, resource: nil)
        case .invalidValue(let message):
            return .init(code: .invalidValue, phase: phase, message: message, source: nil, resource: nil)
        case .limitExceeded(let name):
            let resource: LiquidResource?
            switch name {
            case "sourceBytes": resource = .sourceBytes
            case "outputBytes": resource = .outputBytes
            case "loopIterations": resource = .loopIterations
            case "renderSteps": resource = .renderSteps
            case "parseWork": resource = .other("parseWork")
            case "contextValues": resource = .contextValues
            case "dependencyTemplates": resource = .dependencyTemplates
            case "dependencyNameBytes": resource = .dependencyNameBytes
            // Existing nestingDepth failures do not identify which depth was exhausted.
            default: resource = nil
            }
            return .init(code: .limitExceeded, phase: phase, message: error.description, source: nil, resource: resource)
        }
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
