// SPDX-License-Identifier: Apache-2.0
import Testing
@_spi(LiquidTools) import Liquid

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
        } catch let liquidError as LiquidError where liquidError.code == .syntax {} catch { Issue.record("Legacy error changed: \(error)") }
        do {
            _ = try engine.inspectDependencies(template: "ok", templates: ["bad": "{% if %}"])
            Issue.record("Expected legacy dependency syntax failure")
        } catch let liquidError as LiquidError where liquidError.code == .syntax {} catch { Issue.record("Legacy dependency error changed: \(error)") }
    }
    @Test func recoveredSourceIdentityUsesStoredKey() async throws {
        let requested = "café", stored = "cafe\u{301}"
        let root = try LiquidTemplate("{% render 'alias' %}")
        let resolver = LiquidTemplateNameResolver(select: { _ in requested }, missing: { _ in "missing" })
        let engine = try LiquidEngine(filters: [LiquidFilter("refuse") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let report = try await engine.renderReport(root, options: .init(composition: .lazySources([stored: "{{ 'x' | refuse }}"], resolver: resolver), policy: .recover))
        #expect(report.diagnostics.count == 1)
        if let source = report.diagnostics.first?.source {
            if case .partial(let actual) = source.sourceID { #expect(Array(actual.utf8) == Array(stored.utf8)) }
            else { Issue.record("Expected selected partial identity") }
        } else { Issue.record("Missing selected partial identity") }
        #expect(report.output.contains("witness"))
        #expect(report.output.contains("alias line 1"))
    }

    @Test func parsedSourceIdentityUsesStoredKey() async throws {
        let requested = "café", stored = "cafe\u{301}"
        let root = try LiquidTemplate("{% render 'café' %}")
        let partial = try LiquidTemplate("{{ 'x' | refuse }}")
        let engine = try LiquidEngine(filters: [LiquidFilter("refuse") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let report = try await engine.renderReport(root, options: .init(composition: .parsed([stored: partial]), policy: .recover))
        if let source = report.diagnostics.first?.source {
            if case .partial(let actual) = source.sourceID { #expect(Array(actual.utf8) == Array(stored.utf8)) }
            else { Issue.record("Expected selected partial identity") }
        } else { Issue.record("Missing selected partial identity") }
        #expect(requested != "alias")
    }

    @Test func multilineRecoveryRetainsKnownSourceWithoutSyntheticCoordinates() async throws {
        let root = try LiquidTemplate("{% liquid\n echo 'x' | refuse\n %}")
        let engine = try LiquidEngine(filters: [LiquidFilter("refuse") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let report = try await engine.renderReport(root, options: .init(policy: .recover))
        let issue = try #require(report.diagnostics.first)
        let source = try #require(issue.source)
        if case .root = source.sourceID {} else { Issue.record("Expected root identity") }
        if case .unavailable = source.extent {} else { Issue.record("Unexpected source extent") }
        #expect(source.line == nil && source.column == nil)
    }

    @Test func originalLinesAndNestedPartialIdentities() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("refuse") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let root = try LiquidTemplate("e\u{301}👩‍💻\r\nY\r{{ 'x' | refuse }}")
        let rootReport = try await engine.renderReport(root, options: .init(policy: .recover))
        let rootSource = try #require(rootReport.diagnostics.first?.source)
        if case .root = rootSource.sourceID {} else { Issue.record("Expected root identity") }
        if case .unavailable = rootSource.extent {} else { Issue.record("Unexpected extent") }
        #expect(rootSource.line == 2 && rootSource.column == nil)
        let nestedRoot = try LiquidTemplate("{% render 'outer' %}")
        let outer = try LiquidTemplate("{% render 'inner' %}")
        let inner = try LiquidTemplate("emoji 👩‍💻\r\n{{ 'x' | refuse }}")
        let result = try await engine.renderReport(nestedRoot, options: .init(composition: .parsed(["outer": outer, "inner": inner]), policy: .recover))
        let source = try #require(result.diagnostics.first?.source)
        if case .partial(let name) = source.sourceID { #expect(name == "inner") }
        else { Issue.record("Expected nested partial identity") }
        #expect(source.line == 2 && source.column == nil)
    }

}
