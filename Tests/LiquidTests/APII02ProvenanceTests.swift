// SPDX-License-Identifier: Apache-2.0
import Testing
import Liquid

@Suite struct APII02ProvenanceTests {
    @Test func partialSyntaxProjectionPreservesStoredIdentityAndLegacyErrors() async throws {
        let requested = "café"
        let stored = "cafe\u{301}"
        let root = try LiquidTemplate("{% render 'café' %}")
        let engine = LiquidEngine()
        for policy in [LiquidExecutionPolicy.fail, .recover] {
            do {
                _ = try await engine.renderReport(root, options: .init(composition: .lazySources([stored: "\r\n{% if %}"], resolver: nil), policy: policy))
                Issue.record("Expected lazy partial syntax failure")
            } catch let failure as LiquidOperationFailure {
                #expect(failure.issue.code == .syntax)
                #expect(failure.issue.phase == .compilation)
                if let source = failure.issue.source {
                    if case .partial(let actual) = source.sourceID { #expect(Array(actual.utf8) == Array(stored.utf8)) }
                    else { Issue.record("Expected partial source") }
                    if case .unavailable = source.extent {} else { Issue.record("Unexpected source extent") }
                    #expect(source.line == nil && source.column == nil)
                } else { Issue.record("Missing verified partial identity") }
            }
        }
        let exact = try LiquidTemplateRegistry([.init(requested, .raw("{% if %}"))])
        do {
            _ = try await engine.renderReport(root, options: .init(composition: .exactRegistry(exact)))
            Issue.record("Expected exact partial syntax failure")
        } catch let failure as LiquidOperationFailure {
            if let source = failure.issue.source {
                if case .partial(let actual) = source.sourceID { #expect(Array(actual.utf8) == Array(requested.utf8)) }
                else { Issue.record("Expected exact partial source") }
                if case .unavailable = source.extent {} else { Issue.record("Unexpected source extent") }
            } else { Issue.record("Missing exact partial identity") }
        }
        do {
            _ = try await engine.render(root, partialSources: [stored: "{% if %}"])
            Issue.record("Expected legacy syntax failure")
        } catch LiquidError.syntax {} catch { Issue.record("Legacy error changed: \(error)") }
    }
}
