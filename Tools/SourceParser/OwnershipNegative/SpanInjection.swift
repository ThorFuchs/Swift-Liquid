// Ordinary source coordinates cannot be substituted for an admitted payload.
func injectSpan(_ source: SPSourceBuffer, _ span: SPSourceSpan, _ budget: SPBudget) throws {
    _ = try SOExpressionReader(source: source, payload: span, mode: .lax, depthLimit: 32, budget: budget)
}
