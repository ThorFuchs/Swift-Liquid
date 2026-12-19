// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A parsed, immutable template that can be reused by concurrent render operations.
public struct LiquidTemplate: Sendable {
    internal let ast: ASTNode
    /// Application (non-standard) filter names the template calls, collected by the
    /// compiler's validation walk; decides whether a render can take the synchronous path.
    internal let calledFilters: Set<ScalarKey>
    /// The original Liquid source.
    public let source: String
    /// The Shopify parser mode used to construct this template.
    public let syntaxMode: LiquidSyntaxMode
    /// The independently selected extension profile.
    public let extensionProfile: LiquidExtensionProfile
    /// Parses standard Liquid source.
    /// - Parameters:
    ///   - source: Liquid source retained exactly as supplied.
    ///   - syntaxMode: Parser policy retained by the parsed AST.
    ///   - limits: Source and syntax-depth capacities; rendering applies its own current profile.
    /// - Throws: Syntax, invalid-limit, source/depth capacity or cancellation errors.
    public init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax, limits: LiquidLimits = .default) throws {
        try self.init(source, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)
    }

    /// Parses source with an explicit extension profile and Shopify parser mode.
    /// - Parameters:
    ///   - source: Exact template source.
    ///   - syntaxMode: Shopify parser policy.
    ///   - extensionProfile: Explicit extension grammar.
    ///   - limits: Finite source and syntax-depth capacities.
    /// - Throws: Syntax, capacity or cancellation errors.
    public init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                extensionProfile: LiquidExtensionProfile, limits: LiquidLimits = .default) throws {
        try self.init(source, syntaxMode: syntaxMode, extensionProfile: extensionProfile,
                      limits: limits, diagnosticIdentity: .anonymous)
    }

    // One package-only source-aware compilation entry for consumers that
    // know their actual root/selected partial identity. The public reusable
    // template initializers remain anonymous. No new public API or parse.
    package init(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                 extensionProfile: LiquidExtensionProfile = .standard, limits: LiquidLimits = .default,
                 compilationSourceID: LiquidSourceID) throws {
        let identity: DiagnosticSourceIdentity
        switch compilationSourceID {
        case .root: identity = .root
        case .partial(let name): identity = .partial(ScalarKey(name))
        }
        try self.init(source, syntaxMode: syntaxMode, extensionProfile: extensionProfile,
                      limits: limits, diagnosticIdentity: identity)
    }

    // All public and package source callers share the sole native compiler.
    private init(_ source: String, syntaxMode: LiquidSyntaxMode,
                 extensionProfile: LiquidExtensionProfile, limits: LiquidLimits,
                 diagnosticIdentity: DiagnosticSourceIdentity) throws {
        try limits.validate()
        try Task.checkCancellation()
        guard source.utf8.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        self.source = source
        self.syntaxMode = syntaxMode
        self.extensionProfile = extensionProfile
        do {
            (self.ast, self.calledFilters) = try SONativeCompiler.compile(source, diagnosticIdentity: diagnosticIdentity,
                mode: syntaxMode, extensionProfile: extensionProfile, limits: limits)
        } catch { throw publicError(error) }
    }
}
