// SPDX-License-Identifier: Apache-2.0
// D2B2: projection seams before the source-owned production parser cutover.
import Foundation
import Testing
@_spi(LiquidTools) @testable import Liquid
@testable import LiquidCLI

@Suite struct SourceCompilationProjectionTests {
    @Test func parseWorkUsesExistingResourceAndExplicitCompilationBoundary() throws {
        let error = LiquidError.limitExceeded("parseWork")
        #expect(error.supportsCompilationSourceProjection)
        for name in ["café", "cafe\u{301}"] {
            let failure = ReportPartialSyntaxFailure(name: name, error: error)
            let issue = try #require(failure.projectedIssue)
            #expect(issue.code == .limitExceeded)
            #expect(issue.phase == .compilation)
            #expect(issue.message == error.description)
            guard case .other(let resource)? = issue.resource else {
                Issue.record("Missing explicitly identified resource")
                continue
            }
            #expect(resource == "parseWork")
            let source = try #require(issue.source)
            guard case .partial(let actual) = source.sourceID,
                  case .unavailable = source.extent else {
                Issue.record("Incorrect source provenance")
                continue
            }
            #expect(actual.utf8.elementsEqual(name.utf8))
            #expect(source.line == nil && source.column == nil)
        }
        // A string-valued resource is not proof of compiler origin. Outside
        // a known source compilation boundary, preserve the caller's phase.
        for phase in [LiquidOperationPhase.admission, .rendering, .inspection] {
            let issue = try #require(reportKnownIssue(error, phase: phase))
            #expect(issue.phase == phase && issue.source == nil)
        }
    }

    @Test func syntaxAndOtherResourcesRetainExistingProjection() throws {
        let syntax = LiquidError.syntax(message: "witness", line: 7, column: 8)
        #expect(syntax.supportsCompilationSourceProjection)
        let issue = try #require(ReportPartialSyntaxFailure(name: "p", error: syntax).projectedIssue)
        #expect(issue.code == .syntax && issue.phase == .compilation && issue.message == "witness")
        #expect(issue.resource == nil)
        let source = try #require(issue.source)
        if case .unavailable = source.extent {} else { Issue.record("Unexpected extent") }
        #expect(source.line == nil && source.column == nil)

        let other: [LiquidError] = [
            .limitExceeded("sourceBytes"), .limitExceeded("nestingDepth"),
            .limitExceeded("renderSteps"), .limitExceeded("outputBytes"),
            .limitExceeded("contextValues"), .limitExceeded("foreignCapacity"),
            .rendering("runtime"), .invalidValue("value")
        ]
        for error in other {
            #expect(!error.supportsCompilationSourceProjection)
            #expect(ReportPartialSyntaxFailure(name: "p", error: error).projectedIssue == nil)
            let (status, diagnostic) = CLIDiagnostics.issue(
                CLIParsingFailure(underlying: error, partialName: "p"), stage: .rendering)
            #expect(diagnostic["source"] == nil)
            if case let liquidError = error, liquidError.code == .limitExceeded, liquidError.message == "nestingDepth" {
                #expect(status == 6 && diagnostic["resource"] == nil)
            }
        }
        let unknown = try #require(reportKnownIssue(.limitExceeded("foreignCapacity") as LiquidError,
                                                     phase: .admission))
        #expect(unknown.resource == nil && unknown.phase == .admission)
        let ambiguous = try #require(reportKnownIssue(.limitExceeded("nestingDepth") as LiquidError,
                                                       phase: .rendering))
        #expect(ambiguous.resource == nil && ambiguous.phase == .rendering)
    }

    @Test func cliRootPartialAndDependencyProjection() throws {
        let error = LiquidError.limitExceeded("parseWork")
        let name = "cafe\u{301}👩‍💻"
        let cases: [(any Error, String?)] = [
            (CLIParsingFailure(underlying: error, partialName: nil), nil),
            (CLIParsingFailure(underlying: error, partialName: name), name),
            (LiquidDependencySyntaxFailure(error: error, sourceID: .root), nil),
            (LiquidDependencySyntaxFailure(error: error, sourceID: .partial(name)), name),
            (LiquidOperationFailure(issue: try #require(
                ReportPartialSyntaxFailure(name: name, error: error).projectedIssue)), name)
        ]
        for (failure, partial) in cases {
            // The outer stage is deliberately incorrect for compilation.
            let (status, diagnostic) = CLIDiagnostics.issue(failure, stage: .inspection)
            #expect(status == 6)
            #expect(diagnostic["code"] as? String == "liquid.limit_exceeded")
            #expect(diagnostic["phase"] as? String == "compilation")
            #expect(diagnostic["resource"] as? String == "parseWork")
            #expect(diagnostic["message"] as? String == error.description)
            #expect(diagnostic["severity"] as? String == "error")
            let object = try #require(JSONSerialization.jsonObject(with: CLIDiagnostics.document([diagnostic])) as? [String: Any])
            #expect(object["kind"] as? String == "liquid.diagnostics")
            #expect(object["schemaVersion"] as? Int == 1)
            let items = try #require(object["diagnostics"] as? [[String: Any]])
            #expect(items.count == 1)
            let source = try #require(items.first?["source"] as? [String: Any])
            #expect(source["extent"] as? String == "unavailable")
            #expect(source["role"] as? String == (partial == nil ? "root" : "partial"))
            if let partial {
                let actual = try #require(source["name"] as? String)
                #expect(actual.utf8.elementsEqual(partial.utf8))
                #expect(Set(source.keys) == Set(["role", "extent", "name"]))
            } else {
                #expect(Set(source.keys) == Set(["role", "extent"]))
            }
        }
        let (status, bare) = CLIDiagnostics.issue(error, stage: .compilation)
        #expect(status == 6 && bare["resource"] as? String == "parseWork")
        #expect(bare["phase"] as? String == "compilation" && bare["source"] == nil)
        let (cancelStatus, cancellation) = CLIDiagnostics.issue(CancellationError(), stage: .compilation)
        #expect(cancelStatus == 8 && cancellation["code"] as? String == "cli.cancelled")
        #expect(cancellation["source"] == nil && cancellation["resource"] == nil)
    }

    @Test func callbackThrownParseWorkRemainsForeignInBothPolicies() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in
            throw LiquidError.limitExceeded("parseWork")
        }])
        let filterTemplate = try LiquidTemplate("{{ 'x' | foreign }}")
        let hostTemplate = try LiquidTemplate("{{ object.value }}")
        let host = LiquidHostObject("object", properties: [LiquidHostProperty("value") {
            throw LiquidError.limitExceeded("parseWork")
        }])
        for policy in [LiquidExecutionPolicy.fail, .recover] {
            do {
                _ = try await engine.renderReport(filterTemplate, options: .init(policy: policy))
                Issue.record("Foreign filter failure was recovered")
            } catch let liquidError as LiquidError where liquidError.code == .limitExceeded { let name = liquidError.message;
                #expect(name == "parseWork")
            } catch { Issue.record("Foreign filter failure was reclassified: \(error)") }
            do {
                _ = try await LiquidEngine().renderReport(hostTemplate,
                    options: .init(hostObjects: [host], policy: policy))
                Issue.record("Foreign host failure was recovered")
            } catch let liquidError as LiquidError where liquidError.code == .limitExceeded { let name = liquidError.message;
                #expect(name == "parseWork")
            } catch { Issue.record("Foreign host failure was reclassified: \(error)") }
        }
    }
}
