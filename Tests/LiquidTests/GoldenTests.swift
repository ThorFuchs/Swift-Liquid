// SPDX-License-Identifier: Apache-2.0
// Fixture data is MIT licensed; see Fixtures/LICENSE.
import Foundation
import Testing
@_spi(LiquidTools) import Liquid

private struct GoldenCase: Sendable, CustomTestStringConvertible {
    let object: LiquidObject
    var testDescription: String { string("name") ?? "Unnamed fixture" }
    func string(_ key: String) -> String? {
        guard case .string(let value) = object[key] else { return nil }
        return value
    }
}

private enum GoldenFixtures {
    private static let cache = SuccessfulFixtureCache<[GoldenCase]>()
    static var loaded: Result<[GoldenCase], Error> {
        Result {
            try cache.value {
                guard let url = fixtureURL("golden_liquid") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let document = try LiquidValue(parsing: String(contentsOf: url, encoding: .utf8))
                guard case .object(let root) = document, case .array(let cases) = root["tests"] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return try cases.map { value in
                    guard case .object(let object) = value else { throw CocoaError(.fileReadCorruptFile) }
                    return GoldenCase(object: object)
                }
            }
        }
    }
    static var caseIndices: Range<Int> { 0..<1098 }
    static func fixture(at index: Int) throws -> GoldenCase {
        let cases = try loaded.get()
        guard cases.count == 1098, caseIndices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        return cases[index]
    }
}

private enum CompatibilityProbes {
    private static let cache = SuccessfulFixtureCache<[GoldenCase]>()
    static var loaded: Result<[GoldenCase], Error> {
        Result {
            try cache.value {
                guard let url = fixtureURL("compatibility_probes") else { throw CocoaError(.fileNoSuchFile) }
                let document = try LiquidValue(parsing: String(contentsOf: url, encoding: .utf8))
                guard case .object(let root) = document, case .array(let cases) = root["tests"] else { throw CocoaError(.fileReadCorruptFile) }
                return try cases.map { value in
                    guard case .object(let object) = value else { throw CocoaError(.fileReadCorruptFile) }
                    return GoldenCase(object: object)
                }
            }
        }
    }
    static var caseIndices: Range<Int> { 0..<221 }
    static func fixture(at index: Int) throws -> GoldenCase {
        let cases = try loaded.get()
        guard cases.count == 221, caseIndices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        return cases[index]
    }
}

private enum RecoveredErrors {
    private static let cache = SuccessfulFixtureCache<LiquidObject>()
    static var loaded: Result<LiquidObject, Error> {
        Result {
            try cache.value {
                guard let url = fixtureURL("recovered_errors"),
                      case .object(let root) = try LiquidValue(parsing: String(contentsOf: url, encoding: .utf8)),
                      case .object(let tests) = root["tests"] else { throw CocoaError(.fileReadCorruptFile) }
                return tests
            }
        }
    }
}

@Test("Compatibility probe integrity")
func compatibilityProbeIntegrity() throws {
    #expect(try CompatibilityProbes.loaded.get().count == 221)
}

@Test("Native compatibility probes", arguments: CompatibilityProbes.caseIndices)
private func nativeCompatibilityProbes(_ fixtureIndex: Int) async throws {
    try await renderGoldenFixture(CompatibilityProbes.fixture(at: fixtureIndex))
}

@Test("Golden fixture integrity")
func goldenFixtureIntegrity() throws {
    #expect(try GoldenFixtures.loaded.get().count == 1098)
    #expect(try RecoveredErrors.loaded.get().entries.count == 1)
}

@Test("Golden Liquid", arguments: GoldenFixtures.caseIndices)
private func goldenLiquid(_ fixtureIndex: Int) async throws {
    try await renderGoldenFixture(GoldenFixtures.fixture(at: fixtureIndex))
}

private func renderGoldenFixture(_ fixture: GoldenCase) async throws {
    let source = try #require(fixture.string("template"))
    let context: LiquidObject
    if case .object(let object) = fixture.object["data"] { context = object }
    else { context = [:] }
    var templates: [String: String] = [:]
    let syntaxMode: LiquidSyntaxMode
    if case .array(let tags) = fixture.object["tags"], tags.contains("strict2") { syntaxMode = .strict2 }
    else if case .array(let tags) = fixture.object["tags"], tags.contains("strict") { syntaxMode = .strict }
    else { syntaxMode = .lax }
    if case .object(let object) = fixture.object["templates"] {
        for entry in object.entries {
            if case .string(let source) = entry.value { templates[entry.key] = source }
        }
    }
    if fixture.object["invalid"] == .bool(true) {
        do {
            _ = try await LiquidEngine().render(template: source, context: context, templates: templates, syntaxMode: syntaxMode)
            Issue.record("Expected an error: \(fixture.testDescription)")
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LiquidError {
            switch error.code {
            case .syntax, .runtime: break
            default:
                Issue.record("Operational failure cannot qualify an invalid fixture: \(error)")
            }
        } catch {
            Issue.record("Expected a Liquid language error, received \(error)")
        }
    } else {
        let result = try await LiquidEngine().renderWithDiagnostics(template: source, context: context, templates: templates, syntaxMode: syntaxMode)
        let actual = result.output
        let expectedErrors = try RecoveredErrors.loaded.get()[fixture.string("name") ?? ""] ?? fixture.object["diagnostics"] ?? .array([])
        let observedErrors = LiquidValue.array(result.diagnostics.map { diagnostic in
            var entries: [LiquidObject.Entry] = [
                .init("message", .string(diagnostic.message)),
                .init("line", diagnostic.line.map { LiquidValue.integer(Int64($0)) } ?? .null)
            ]
            if let name = diagnostic.templateName { entries.append(.init("templateName", .string(name))) }
            return .object(LiquidObject(entries))
        })
        #expect(observedErrors == expectedErrors)
        // A host object forces the async renderer; without one the engine takes
        // the generated synchronous path. Both must agree on every fixture.
        let probe = LiquidHostObject("sync_path_probe", properties: [])
        let asyncResult = try await LiquidEngine().renderWithDiagnostics(template: source, context: context,
            hostObjects: [probe], templates: templates, syntaxMode: syntaxMode)
        #expect(asyncResult.output.utf8.elementsEqual(actual.utf8), "Synchronous and async render paths disagree")
        #expect(asyncResult.diagnostics == result.diagnostics, "Synchronous and async render paths disagree on diagnostics")
        if case .array(let errors) = expectedErrors, errors.isEmpty {
            let direct = try await LiquidEngine().render(template: source, context: context, templates: templates, syntaxMode: syntaxMode)
            #expect(direct.utf8.elementsEqual(actual.utf8), "Raising and diagnostic render paths disagree")
        } else {
            let failure = await #expect(throws: LiquidError.self) {
                try await LiquidEngine().render(template: source, context: context, templates: templates, syntaxMode: syntaxMode)
            }
            guard case let liquidError? = failure, liquidError.code == .runtime else { Issue.record("Expected a runtime failure from the raising API"); return }
        }
        try await expectOriginRecordingKeepsOutput(source, context: context, templates: templates, syntaxMode: syntaxMode,
                                                   fixture: fixture.testDescription)
        if let expected = fixture.string("result") { #expect(actual.utf8.elementsEqual(expected.utf8), "Actual: \(actual.debugDescription); expected: \(expected.debugDescription)") }
        else if case .array(let results) = fixture.object["results"] {
            #expect(results.contains { value in
                if case .string(let expected) = value { return actual.utf8.elementsEqual(expected.utf8) }
                return false
            })
        }
        else { Issue.record("Fixture has no expected output") }
    }
}

@Test("Field reads are located in every golden template")
func goldenFieldReadsAreLocated() throws {
    var total = 0
    var unlocated: [String] = []
    for index in GoldenFixtures.caseIndices {
        let fixture = try GoldenFixtures.fixture(at: index)
        guard fixture.object["invalid"] != .bool(true), let source = fixture.string("template") else { continue }
        let syntaxMode: LiquidSyntaxMode
        if case .array(let tags) = fixture.object["tags"], tags.contains("strict2") { syntaxMode = .strict2 }
        else if case .array(let tags) = fixture.object["tags"], tags.contains("strict") { syntaxMode = .strict }
        else { syntaxMode = .lax }
        guard let result = try? LiquidEngine().inspectFieldReads(template: source, syntaxMode: syntaxMode) else { continue }
        let bytes = Array(source.utf8)
        for read in result.reads {
            total += 1
            guard let range = read.range else {
                unlocated.append("\(fixture.testDescription): \(read.path)")
                continue
            }
            let spelled = String(decoding: bytes[range.utf8], as: UTF8.self)
            #expect(spelled.hasPrefix(read.path.root), "\(fixture.testDescription): \(spelled) vs \(read.path)")
        }
    }
    #expect(total > 900)
    #expect(unlocated.isEmpty, "\(unlocated.count) of \(total) reads unlocated: \(unlocated.prefix(30))")
}

/// Recording output origins must not change a single output byte, and its map
/// must cover the output exactly.
private func expectOriginRecordingKeepsOutput(_ source: String, context: LiquidObject, templates: [String: String],
                                              syntaxMode: LiquidSyntaxMode, fixture: String) async throws {
    let template = try LiquidTemplate(source, syntaxMode: syntaxMode)
    let composition: LiquidComposition = templates.isEmpty ? .none : .lazySources(templates, resolver: nil)
    let plain: String?
    do {
        plain = try await LiquidEngine().renderReport(template, context: context,
                                                      options: .init(composition: composition, policy: .recover)).output
    } catch is CancellationError { throw CancellationError() } catch { plain = nil }
    let recorded: LiquidRenderReport?
    do {
        recorded = try await LiquidEngine().renderReport(template, context: context,
            options: .init(composition: composition, policy: .recover, recordOrigins: LiquidOriginRecording()))
    } catch is CancellationError { throw CancellationError() } catch { recorded = nil }
    #expect((plain == nil) == (recorded == nil), "\(fixture): recording changed whether the report succeeds")
    guard let plain, let recorded else { return }
    #expect(recorded.output.utf8.elementsEqual(plain.utf8), "\(fixture): recording changed the output")
    let map = try #require(recorded.origins)
    var offset = 0
    for segment in map.segments {
        #expect(segment.output.lowerBound == offset && !segment.output.isEmpty, "\(fixture): segments must be gapless")
        offset = segment.output.upperBound
    }
    #expect(offset == recorded.output.utf8.count, "\(fixture): segments must cover the output")
    // Rendering into a sink writes exactly the same bytes.
    let sink = LiquidStringSink()
    let streamed = try await LiquidEngine().renderReport(template, context: context,
        options: .init(composition: composition, policy: .recover), into: sink)
    let written = await sink.output
    #expect(written.utf8.elementsEqual(plain.utf8), "\(fixture): the sink received different bytes")
    #expect(streamed.output.isEmpty && streamed.outputByteCount == plain.utf8.count, "\(fixture): sink report")
    // Recording a read set does not change the output either.
    let read = try await LiquidEngine().renderReport(template, context: context,
        options: .init(composition: composition, policy: .recover, recordReads: LiquidReadRecording()))
    #expect(read.output.utf8.elementsEqual(plain.utf8) && read.reads != nil, "\(fixture): read recording changed the output")
}
