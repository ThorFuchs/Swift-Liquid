// SPDX-License-Identifier: Apache-2.0
// Upstream date inputs and their source are BSD-2-Clause; see Licenses/RubyDate.
import Foundation
import Testing
@testable import Liquid

private struct DateCase: Sendable, CustomTestStringConvertible {
    let object: LiquidObject
    var testDescription: String { string("name") ?? "Unnamed date case" }
    func string(_ key: String) -> String? {
        if case .string(let value) = object[key] { return value }; return nil
    }
}

private enum DateCases {
    static func load(_ name: String) throws -> [DateCase] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
              case .object(let root) = try LiquidValue(json: String(contentsOf: url, encoding: .utf8)),
              case .array(let cases) = root["tests"] else { throw CocoaError(.fileReadCorruptFile) }
        return try cases.map { value in
            guard case .object(let object) = value else { throw CocoaError(.fileReadCorruptFile) }
            return DateCase(object: object)
        }
    }
    static var grammar: Result<[DateCase], Error> { Result { try load("ruby_date_cases") } }
    static var filters: Result<[DateCase], Error> { Result { try load("date_filter_cases") } }
    static var grammarIndices: Range<Int> { 0..<337 }
    static var filterIndices: Range<Int> { 0..<376 }
    static func grammarCase(at index: Int) throws -> DateCase {
        let cases = try grammar.get()
        guard cases.count == 337, grammarIndices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        return cases[index]
    }
    static func filterCase(at index: Int) throws -> DateCase {
        let cases = try filters.get()
        guard cases.count == 376, filterIndices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        return cases[index]
    }
}

@Test func dateFixtureIntegrity() throws {
    #expect(try DateCases.grammar.get().count == 337)
    #expect(try DateCases.filters.get().count == 376)
}

@Test("Ruby date grammar", arguments: DateCases.grammarIndices)
private func rubyDateGrammar(_ fixtureIndex: Int) throws {
    let fixture = try DateCases.grammarCase(at: fixtureIndex)
    var parser = try RubyDateParser(try #require(fixture.string("input")), completeYear: fixture.object["completeYear"] == true)
    let fields = try parser.parse()
    var actual: [String: LiquidValue] = [:]
    let numbers: [(String, Int?)] = [("year", fields.year), ("mon", fields.month), ("mday", fields.day), ("yday", fields.ordinal), ("hour", fields.hour), ("min", fields.minute), ("sec", fields.second)]
    for (key, value) in numbers { if let value { actual[key] = .integer(value) } }
    if let zone = fields.zone { actual["zone"] = .string(zone) }
    if var fraction = fields.fraction {
        while fraction.last == "0" { fraction.removeLast() }
        actual["fraction"] = .string(fraction)
    }
    guard case .object(let expected) = fixture.object["fields"] else { Issue.record("Missing expected date fields"); return }
    #expect(Set(actual.keys) == Set(expected.entries.map(\.key)))
    for entry in expected.entries { #expect(actual[entry.key] == entry.value, "Field \(entry.key)") }
}

@Test("Public date parsing", arguments: DateCases.filterIndices)
private func publicDateParsing(_ fixtureIndex: Int) async throws {
    let fixture = try DateCases.filterCase(at: fixtureIndex)
    guard case .integer(let seconds) = fixture.object["referenceTime"], case .object(let data) = fixture.object["data"] else { Issue.record("Missing date context or base clock"); return }
    let engine = LiquidEngine(referenceTime: Date(timeIntervalSince1970: Double(seconds)))
    let source = try #require(fixture.string("template"))
    if fixture.object["outsideYearDomain"] == true {
        let error = await #expect(throws: LiquidError.self) { try await engine.render(template: source, context: data, syntaxMode: .strict) }
        guard case .invalidValue? = error else { Issue.record("Expected an explicit supported-year failure"); return }
    } else {
        let result = try await engine.renderWithDiagnostics(template: source, context: data, syntaxMode: .strict)
        #expect(result.diagnostics.isEmpty)
        let expected = try #require(fixture.string("result"))
        #expect(result.output.utf8.elementsEqual(expected.utf8), "Actual: \(result.output.debugDescription); expected: \(expected.debugDescription)")
        let direct = try await engine.render(template: source, context: data, syntaxMode: .strict)
        #expect(direct.utf8.elementsEqual(expected.utf8))
    }
}

@Test func dateClockAndAdjacentZonePreserveFields() throws {
    let rows: [(String, Int, Int?, Int?, String?)] = [
        ("Jan 2 2020 12:34:56+05:30", 12, 34, 56, "+05:30"),
        ("Jan 2 2020 12:34:56 UTC", 12, 34, 56, "UTC"),
        ("Jan 2 2020 12:34:56", 12, 34, 56, nil),
        ("Jan 2 2020 1h2m3s PST dst", 1, 2, 3, "PST dst"),
        ("Jan 2 2020 12 a.m. UTC", 0, nil, nil, "UTC"),
        ("Jan 2 2020 12:34 Pacific Standard time", 12, 34, nil, "Pacific Standard time"),
    ]
    for (input, hour, minute, second, zone) in rows {
        var parser = try RubyDateParser(input)
        let result = try parser.parse()
        #expect(result.year == 2020 && result.month == 1 && result.day == 2, "\(input)")
        #expect(result.hour == hour && result.minute == minute && result.second == second, "\(input)")
        #expect(result.zone.map { Array($0.utf8) } == zone.map { Array($0.utf8) }, "\(input)")
    }
}
