// SPDX-License-Identifier: Apache-2.0
import Testing
@_spi(LiquidTools) @testable import Liquid

/// `Error.liquidIssue` reads every Liquid error type as one `LiquidIssue` (5.0 migration path).
@Suite("Error.liquidIssue")
struct IssueProjectionTests {
    @Test func reportFailureKeepsItsIssue() async throws {
        let root = try LiquidTemplate("a\n{{ 1 | divided_by: 0 }}")
        do {
            _ = try await LiquidEngine().renderReport(root)
            Issue.record("Expected a report failure")
        } catch let failure as LiquidError {
            let issue = try #require((failure as any Error).liquidIssue)
            #expect(issue.code == failure.issue.code)
            #expect(issue.message == failure.issue.message)
            #expect(issue.bytesWritten == failure.bytesWritten)
            #expect(issue.jsonPointer == nil)
        }
    }

    @Test func legacyErrorCasesMapToTheirCodes() throws {
        do {
            _ = try LiquidTemplate("{% if %}")
            Issue.record("Expected a syntax error")
        } catch {
            let issue = try #require(error.liquidIssue)
            #expect(issue.code == .syntax)
            #expect(issue.phase == .compilation)
            #expect(issue.source == nil)
        }
        #expect(LiquidError.rendering("x").liquidIssue?.code == .runtime)
        #expect(LiquidError.invalidValue("x").liquidIssue?.code == .invalidValue)
        let limit = try #require(LiquidError.limitExceeded("outputBytes").liquidIssue)
        #expect(limit.code == .limitExceeded)
        if case .outputBytes? = limit.resource {} else { Issue.record("Expected outputBytes") }
    }

    @available(*, deprecated)
    @Test func locatedRenderFailureKeepsLineAndPartial() async throws {
        let outer = try LiquidTemplate("{% render 'inner' %}")
        let inner = try LiquidTemplate("one\n{{ 1 | divided_by: 0 }}")
        do {
            _ = try await LiquidEngine().renderLocatingFailures(outer, templates: ["inner.liquid": inner])
            Issue.record("Expected a located failure")
        } catch {
            let issue = try #require(error.liquidIssue)
            #expect(issue.code == .runtime)
            #expect(issue.message == "divided by 0")
            #expect(issue.source?.line == 2)
            if case .partial("inner")? = issue.source?.sourceID {} else { Issue.record("Expected the partial") }
        }
    }

    @Test func jsonInputErrorCarriesItsPointer() throws {
        do {
            _ = try LiquidObject(encoding: ["a", "b"])
            Issue.record("Expected a JSON error")
        } catch {
            let issue = try #require(error.liquidIssue)
            #expect(issue.code == .invalidJSON)
            #expect(issue.phase == .admission)
            #expect(issue.jsonPointer == "")
            #expect(issue.source == nil)
        }
    }

    @Test func callbackAndSystemFailuresMap() {
        #expect(LiquidCallbackFailure("no").liquidIssue?.code == .recoverableHost)
        #expect(LiquidCallbackFailure("no").liquidIssue?.message == "no")
        #expect(LiquidError.incompatibleProfile.liquidIssue?.code == .invalidConfiguration)
        let unavailable = LiquidError.systemUnavailable(property: .descriptor, state: .notAdmitted)
        #expect(unavailable.liquidIssue?.code == .systemUnavailable)
        #expect(unavailable.systemProperty == .descriptor)
        #expect(LiquidError.templateNotFound("page").liquidIssue?.message == "Template not found: page")
        #expect(LiquidError.templateCacheFull("maximumTemplates").liquidIssue?.code == .limitExceeded)
    }

    @Test func foreignAndCancelledErrorsAreNotIssues() {
        struct Foreign: Error {}
        #expect(CancellationError().liquidIssue == nil)
        #expect(Foreign().liquidIssue == nil)
    }
}
