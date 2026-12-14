// SPDX-License-Identifier: Apache-2.0
import Testing
import Foundation
@testable import Liquid
@testable import LiquidCLI

@Suite struct CLIDiagnosticProjectionTests {
    @Test func invalidSourceCoordinatesAreRejected() async {
        let invalid: [LiquidSourceLocation] = [
            .init(sourceID: .root, extent: .exact(startUTF8: 8, endUTF8: 3), line: nil, column: nil),
            .init(sourceID: .root, extent: .containing(startUTF8: -1, endUTF8: 3), line: nil, column: nil),
            .init(sourceID: .root, extent: .point(utf8Offset: -1), line: nil, column: nil),
            .init(sourceID: .root, extent: .unavailable, line: 0, column: nil),
            .init(sourceID: .partial("x"), extent: .unavailable, line: nil, column: 0),
        ]
        for source in invalid {
            let issue = LiquidIssue(code: .runtime, phase: .rendering, message: "witness", source: source, resource: nil)
            let (status, diagnostic) = CLIDiagnostics.issue(LiquidOperationFailure(issue: issue), stage: .rendering)
            #expect(status == 70)
            #expect(diagnostic["code"] as? String == "cli.internal")
            #expect(diagnostic["source"] == nil)
        }
        // On a case-sensitive filesystem canonically equivalent byte spellings
        // are not assumed to be the same path; actual inode aliases are checked separately.
        #expect(!CLIFileSafety.samePath("/tmp/café", "/tmp/cafe\u{301}", caseSensitive: true))
        #expect(CLIFileSafety.samePath("/tmp/a", "/tmp/a", caseSensitive: true))
        #expect(CLIFileSafety.samePath("/tmp/a", "/tmp/A", caseSensitive: false))
        let (cancelStatus, cancellation) = CLIDiagnostics.issue(CancellationError(), stage: .rendering)
        #expect(cancelStatus == 8 && cancellation["code"] as? String == "cli.cancelled")
        let observed = await Task { () -> (Bool, Int32) in
            withUnsafeCurrentTask { $0?.cancel() }
            var stage: CLIStage = .arguments
            do {
                try await LiquidCommand.run(["validate", #filePath], stage: &stage)
                return (false, 0)
            } catch {
                return (error is CancellationError, CLIDiagnostics.issue(error, stage: stage).0)
            }
        }.value
        #expect(observed.0 && observed.1 == 8)
        let (ambiguousStatus, ambiguous) = CLIDiagnostics.issue(LiquidError.limitExceeded("nestingDepth"), stage: .rendering)
        #expect(ambiguousStatus == 6 && ambiguous["resource"] == nil)
        let specialized = LiquidIssue(code: .limitExceeded, phase: .inspection, message: "witness", source: nil, resource: .other("specialCapacity"))
        let (specialStatus, special) = CLIDiagnostics.issue(LiquidOperationFailure(issue: specialized), stage: .inspection)
        #expect(specialStatus == 6 && special["resource"] as? String == "specialCapacity")
        let (registryStatus, registry) = CLIDiagnostics.issue(LiquidTemplateRegistry.AdmissionError.limitExceeded(.entryCount), stage: .input)
        #expect(registryStatus == 6 && registry["resource"] as? String == "registryEntries")
        let (configStatus, config) = CLIDiagnostics.issue(LiquidTemplateRegistry.AdmissionError.invalidLimits, stage: .input)
        #expect(configStatus == 2 && config["code"] as? String == "liquid.invalid_configuration")
    }
    @Test func missingVolumeMetadataPreservesProvenDistinctEntries() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let lower = root.appendingPathComponent("root.liquid")
        let upper = root.appendingPathComponent("ROOT.LIQUID")
        try Data("source".utf8).write(to: lower)
        let distinct = !manager.fileExists(atPath: upper.path)
        #expect(CLIFileSafety.aliases(lower, lower, caseSensitive: nil))
        #expect(CLIFileSafety.aliases(lower, upper, caseSensitive: false))
        #expect(CLIFileSafety.aliases(lower, upper, caseSensitive: nil) == !distinct)
        #expect(CLIFileSafety.aliases(upper, lower, caseSensitive: nil) == !distinct)
        if distinct {
            #expect(!CLIFileSafety.aliases(lower, upper, caseSensitive: true))
            try Data("output".utf8).write(to: upper)
            #expect(!CLIFileSafety.aliases(lower, upper, caseSensitive: nil))
            try manager.removeItem(at: upper)
            #if !os(WASI)
            // Listed WASI exclusion (plan WP16): WASI runtimes refuse hard links (EPERM), so
            // the hard-link alias case runs on every other platform only.
            try manager.linkItem(at: lower, to: upper)
            #expect(CLIFileSafety.aliases(lower, upper, caseSensitive: nil))
            #expect(CLIFileSafety.aliases(lower, upper, caseSensitive: true))
            try manager.removeItem(at: upper)
            #endif
            #if os(WASI)
            // WASI forbids absolute symlink targets; a relative target is the same dangling link.
            try manager.createSymbolicLink(atPath: upper.path, withDestinationPath: "absent")
            #else
            try manager.createSymbolicLink(at: upper, withDestinationURL: root.appendingPathComponent("absent"))
            #endif
            #expect(CLIFileSafety.aliases(lower, upper, caseSensitive: nil))
        }
        let missing = root.appendingPathComponent("missing")
        let missingUpper = root.appendingPathComponent("MISSING")
        #expect(CLIFileSafety.aliases(missing, missingUpper, caseSensitive: nil))
        #expect(!CLIFileSafety.aliases(missing, missingUpper, caseSensitive: true))
        #expect(!CLIFileSafety.aliases(lower, missing, caseSensitive: nil))
        #expect(try Data(contentsOf: lower) == Data("source".utf8))
    }

    @Test func validPartialIdentityAndUnavailableExtentArePresented() throws {
        let name = "cafe\u{301}👩‍💻"
        let source = LiquidSourceLocation(sourceID: .partial(name), extent: .unavailable, line: nil, column: nil)
        let issue = LiquidIssue(code: .syntax, phase: .compilation, message: "witness", source: source, resource: nil)
        let (status, diagnostic) = CLIDiagnostics.issue(LiquidOperationFailure(issue: issue), stage: .compilation)
        #expect(status == 4)
        let data = CLIDiagnostics.document([diagnostic])
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(object["diagnostics"] as? [[String: Any]])
        let location = try #require(items.first?["source"] as? [String: Any])
        #expect((location["name"] as? String).map { Array($0.utf8) } == Array(name.utf8))
        #expect(location["extent"] as? String == "unavailable")
        #expect(location["startUTF8"] == nil && location["line"] == nil)
    }

    @Test func oversizedPartialNameUsesBoundedOverflowDocument() throws {
        let source = LiquidSourceLocation(sourceID: .partial(String(repeating: "é", count: 40_000)), extent: .unavailable, line: nil, column: nil)
        let issue = LiquidIssue(code: .syntax, phase: .compilation, message: "witness", source: source, resource: nil)
        let (status, diagnostic) = CLIDiagnostics.issue(LiquidOperationFailure(issue: issue), stage: .compilation)
        let data = CLIDiagnostics.document([diagnostic])
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(object["diagnostics"] as? [[String: Any]])
        #expect(status == 4)
        #expect(data.count <= 65_536 && data.last == 10)
        #expect(items.count == 1 && items.first?["code"] as? String == "cli.diagnostics_overflow")
    }

}
