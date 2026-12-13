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
    private static let grammarCache = SuccessfulFixtureCache<[DateCase]>()
    static var grammar: Result<[DateCase], Error> { Result { try grammarCache.value { try load("ruby_date_cases") } } }
    private static let filtersCache = SuccessfulFixtureCache<[DateCase]>()
    static var filters: Result<[DateCase], Error> { Result { try filtersCache.value { try load("date_filter_cases") } } }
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
    for (key, value) in numbers { if let value { actual[key] = .integer(Int64(value)) } }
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

@Test func dateTimeZoneSuffixRemainsAnchored() throws {
    let vectors: [(String, Int, Int, Int?, String?, String?)] = [
        ("2020-01-02 04:05:06.123+05:30", 4, 5, 6, "123", "+05:30"),
        ("2020-01-02 10:20 p.m. UTC", 22, 20, nil, nil, "UTC"),
        ("2020-01-02 02:29:34 MET DST", 2, 29, 34, nil, "MET DST"),
        ("2020-01-02 02:29:34 E. Australia Standard Time", 2, 29, 34, nil, "E. Australia Standard Time"),
        ("2020-01-02 23:55:21", 23, 55, 21, nil, nil),
        ("10:20 2020-01-02 UTC", 10, 20, nil, nil, nil),
    ]
    for (input, hour, minute, second, fraction, zone) in vectors {
        var parser = try RubyDateParser(input, completeYear: false)
        let fields = try parser.parse()
        #expect(fields.year == 2020 && fields.month == 1 && fields.day == 2, "Calendar: \(input)")
        #expect(fields.hour == hour && fields.minute == minute && fields.second == second, "Clock: \(input)")
        #expect(fields.fraction == fraction && fields.zone == zone, "Suffix: \(input)")
    }
}
