// SPDX-License-Identifier: Apache-2.0
// Standalone comparison-only entry. Never compiled by SwiftPM Liquid.
// The Lexer/Parser source objects are the frozen pre-cutover oracle in Tests.
extension LiquidTemplate {
    fileprivate init(historicalOracleAST: ASTNode, original: String,
                     mode: LiquidSyntaxMode, extensionProfile: LiquidExtensionProfile) {
        self.ast = historicalOracleAST
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = extensionProfile
    }
}

func historicalTemplate(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                        extensionProfile: LiquidExtensionProfile = .standard,
                        limits: LiquidLimits = .default) throws -> LiquidTemplate {
    try limits.validate()
    try Task.checkCancellation()
    guard source.utf8.count <= limits.sourceBytes else {
        throw LiquidError.limitExceeded("sourceBytes")
    }
    do {
        let tokens = try Lexer(source, sourceProvenance: .original(.anonymous),
            syntaxMode: syntaxMode, extensionProfile: extensionProfile).tokenize()
        let ast = try Parser(consuming: tokens, source: source,
            sourceProvenance: .original(.anonymous), syntaxMode: syntaxMode,
            extensionProfile: extensionProfile, maxNestingDepth: limits.nestingDepth).parse()
        try validateTemplate(ast, limits: limits)
        try Task.checkCancellation()
        return LiquidTemplate(historicalOracleAST: ast, original: source,
            mode: syntaxMode, extensionProfile: extensionProfile)
    } catch { throw publicError(error) }
}
