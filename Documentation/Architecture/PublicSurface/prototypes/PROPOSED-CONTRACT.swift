// API-01 sketch only: no renderer or behavior is implemented here.
import Liquid

public enum DraftComposition: Sendable {
    case none
    case exact(LiquidTemplateRegistry)
    case lazySources([String: String], LiquidTemplateNameResolver?)
}
public enum DraftRecovery: Sendable { case fail, collectDiagnostics }
public struct DraftOptions: Sendable {
    public let composition: DraftComposition
    public let recovery: DraftRecovery
    public let collectMetrics: Bool
    public init(composition: DraftComposition, recovery: DraftRecovery, collectMetrics: Bool) {
        self.composition = composition; self.recovery = recovery; self.collectMetrics = collectMetrics
    }
}
public struct DraftReport: Sendable {
    public let output: String
    public let diagnostics: [LiquidDiagnostic]
    public let metrics: LiquidRenderMetrics?
    public var hasDiagnostics: Bool { !diagnostics.isEmpty }
}
