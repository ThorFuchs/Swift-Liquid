// API-03 normative proposal: design and type-check model only, NOT implemented.
import Liquid

public enum LiquidComposition: Sendable {
    case none
    case parsed([String: LiquidTemplate])
    case lazySources([String: String], resolver: LiquidTemplateNameResolver?)
    case exactRegistry(LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax)
}
public enum LiquidExecutionPolicy: Sendable { case fail, recover }
public struct LiquidReportOptions: Sendable {
    public let composition: LiquidComposition
    public let hostObjects: [LiquidHostObject]
    public let policy: LiquidExecutionPolicy
    public let collectMetrics: Bool
    public init(composition: LiquidComposition = .none,
                hostObjects: [LiquidHostObject] = [],
                policy: LiquidExecutionPolicy = .fail,
                collectMetrics: Bool = false) {
        self.composition = composition; self.hostObjects = hostObjects
        self.policy = policy; self.collectMetrics = collectMetrics
    }
}
public enum LiquidDiagnosticCode: String, Sendable {
    case syntax = "liquid.syntax"
    case runtime = "liquid.runtime"
    case invalidValue = "liquid.invalid_value"
    case invalidConfiguration = "liquid.invalid_configuration"
    case limitExceeded = "liquid.limit_exceeded"
    case recoverableHost = "liquid.recoverable_host"
}
public enum LiquidOperationPhase: String, Sendable {
    case admission, compilation, rendering, inspection
}
public enum LiquidSourceExtent: Sendable {
    case exact(startUTF8: Int, endUTF8: Int)
    case containing(startUTF8: Int, endUTF8: Int)
    case point(utf8Offset: Int)
    case unavailable
}
public enum LiquidSourceID: Sendable { case root, partial(String) }
public struct LiquidSourceLocation: Sendable {
    public let sourceID: LiquidSourceID
    public let extent: LiquidSourceExtent
    public let line: Int?
    public let column: Int?
}
public enum LiquidResource: Sendable {
    case sourceBytes, outputBytes, loopIterations, nestingDepth, renderingDepth
    case renderSteps, contextValues
    case registryEntries, registryNameBytes, registryNameLength
    case dependencyTemplates, dependencyNameBytes
    case other(String)
}
public struct LiquidIssue: Sendable {
    public let code: LiquidDiagnosticCode
    public let phase: LiquidOperationPhase
    public let message: String
    public let source: LiquidSourceLocation?
    public let resource: LiquidResource?
}
public struct LiquidOperationFailure: Error, Sendable {
    public let issue: LiquidIssue
}
public struct LiquidRenderReport: Sendable {
    public let output: String
    public let diagnostics: [LiquidIssue]
    public let metrics: LiquidRenderMetrics?
    public var hasErrors: Bool { !diagnostics.isEmpty }
}
extension LiquidEngine {
    // These bodies are traps solely to allow type-checking the proposed signatures.
    public func compile(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                        extensionProfile: LiquidExtensionProfile = .standard) throws -> LiquidTemplate {
        fatalError("API-03 compile-only prototype")
    }
    public func renderReport(_ template: LiquidTemplate,
                             context: LiquidObject = [:],
                             options: LiquidReportOptions = .init()) async throws -> LiquidRenderReport {
        fatalError("API-03 compile-only prototype")
    }
}
