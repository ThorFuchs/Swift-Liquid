// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
import Testing

@Suite("WP2 JSON bridge and number rule")
struct JSONBridgeTests {
    private func rejection(_ text: String, numbers: LiquidJSONNumberPolicy = .standard) -> LiquidJSONError? {
        #expect(throws: LiquidJSONError.self) { try LiquidValue(parsing: text, numbers: numbers) }
    }

    @Test func integersMustFitInt64Exactly() throws {
        #expect(try LiquidValue(parsing: "9223372036854775807") == .integer(.max))
        #expect(try LiquidValue(parsing: "-9223372036854775808") == .integer(.min))
        #expect(try LiquidValue(parsing: "-0") == .integer(0))
        for text in ["9223372036854775808", "-9223372036854775809", "12345678901234567890"] {
            let error = rejection(text)
            #expect(error?.pointer == "")
            #expect(try LiquidValue(parsing: text, numbers: .nearestDouble) == .number(Double(text)!))
        }
    }

    @Test func fractionsAndExponentsBecomeTheNearestFiniteDouble() throws {
        #expect(try LiquidValue(parsing: "0.1") == .number(0.1))
        #expect(try LiquidValue(parsing: "1.0") == .number(1.0))
        #expect(try LiquidValue(parsing: "1E2") == .number(100))
        #expect(try LiquidValue(parsing: "1e308") == .number(1e308))
        #expect(try LiquidValue(parsing: "1e-400") == .number(0))
        guard case .number(let negativeZero) = try LiquidValue(parsing: "-0.0") else { Issue.record("Expected Double"); return }
        #expect(negativeZero == 0 && negativeZero.sign == .minus)
        for policy in [LiquidJSONNumberPolicy.standard, .nearestDouble] {
            #expect(rejection("1e309", numbers: policy)?.pointer == "")
            #expect(rejection("[-1e309]", numbers: policy)?.pointer == "/0")
        }
    }

    @Test func rejectedNumbersNameAnEscapedJSONPointer() {
        let text = #"{"a":[1,{"b/c":{"~x":[0,123456789012345678901]}}]}"#
        let error = rejection(text)
        #expect(error?.pointer == "/a/1/b~1c/~0x/1")
        #expect(error?.description == "JSON at /a/1/b~1c/~0x/1: Number is outside the Liquid integer or finite Double range")
        #expect(throws: Never.self) { try LiquidValue(parsing: text, numbers: .nearestDouble) }
    }

    @Test func syntaxErrorsCarryOffsetLineAndColumn() {
        let duplicate = rejection("{\n  \"a\": 1,\n  \"a\": 2\n}")
        #expect(duplicate?.message == "Duplicate object key")
        #expect(duplicate?.line == 3 && duplicate?.pointer == nil)
        #expect(duplicate.map { $0.byteOffset > 0 && $0.column != nil } == true)
        #expect(rejection("[1] 2")?.message == "Trailing data")
        #expect(rejection("[1,")?.message == "Unexpected end of input")
        let nested = String(repeating: "[", count: 128) + String(repeating: "]", count: 128)
        #expect(throws: Never.self) { try LiquidValue(parsing: nested) }
        #expect(rejection("[" + nested + "]")?.message.hasPrefix("Exceeds the JSON limit") == true)
    }

    @Test func bytesDataAndStringInputsAgree() throws {
        let text = #"{"name":"Ada","n":[1,2.5,null,true]}"#
        let expected = try LiquidValue(parsing: text)
        #expect(try LiquidValue(parsing: Array(text.utf8)) == expected)
        #expect(try LiquidValue(parsing: Data(text.utf8)) == expected)
        #expect(try LiquidValue(JSON.parse(text)) == expected)
    }

    @Test func everyLiquidValueCaseRoundTripsThroughJSON() throws {
        let value: LiquidValue = [
            "null": nil, "bool": true, "min": .integer(.min), "max": .integer(.max),
            "double": 0.1, "whole": 2.0, "text": "é e\u{301}",
            "array": [1, [2, [3]], [:]], "object": ["z": 1, "a": ["b": []]],
        ]
        let json = try JSON(value)
        #expect(try LiquidValue(json) == value)
        guard case .object(let object) = json else { Issue.record("Expected object"); return }
        #expect(object.members.map(\.key.string) == ["null", "bool", "min", "max", "double", "whole", "text", "array", "object"])
    }

    @Test func nonFiniteDoublesCannotBecomeJSON() {
        for number in [Double.nan, .infinity, -.infinity] {
            let error = #expect(throws: LiquidJSONError.self) { try JSON(["a": [1, .number(number)]]) }
            #expect(error?.pointer == "/a/1")
        }
    }

    @Test func numbersWithoutALexemeUseTheirValue() throws {
        let json = JSON.array([.number(JSONNumber(integer: Int64(7))), .number(try JSONNumber.fromFiniteDouble(0.5))])
        #expect(try LiquidValue(json) == [7, 0.5])
    }

    @Test func conversionToJSONAppliesTheDepthLimit() throws {
        func nested(_ depth: Int) -> LiquidValue {
            var value: LiquidValue = 1
            for index in 0..<depth { value = index.isMultiple(of: 2) ? [value] : ["k": value] }
            return value
        }
        #expect(try LiquidValue(JSON(nested(120))) == nested(120))
        let error = #expect(throws: LiquidJSONError.self) { try JSON(nested(1_000)) }
        #expect(error?.message.hasPrefix("Exceeds the JSON limit") == true && error?.pointer?.isEmpty == false)
    }

    /// Every input the 3.0 reader accepted converts identically, except integers
    /// outside `Int64`, which now throw and match under `.nearestDouble`.
    @Test func newReaderMatchesThe30ReaderOnTheCorpus() throws {
        var corpus = [
            "[true,0,9007199254740993,0.5,null]", #"{"é":1,"é":2}"#, "-0", "-0.0", "1E2", "1e-7",
            "0.30000000000000004", "123456789012345678901234567890", "[1e308,-1e-320]", " \n[ ]\t",
            #""😀 \u0000""#, #"{"a":{"b":[{"c":null}]}}"#,
        ]
        let fixtures = try #require(fixtureURL("U3ExactGraphOracles")).deletingLastPathComponent()
        if let files = FileManager.default.enumerator(at: fixtures, includingPropertiesForKeys: nil) {
            for case let url as URL in files where url.pathExtension == "json" {
                corpus.append(try String(contentsOf: url, encoding: .utf8))
            }
        }
        #expect(corpus.count > 12)
        var checked = 0
        for text in corpus {
            let old = try? HistoricalJSONReader.read(text)
            do {
                let new = try LiquidValue(parsing: text)
                #expect(new == old, "\(text.prefix(80))")
            } catch let error as LiquidJSONError {
                #expect(error.pointer != nil, "\(text.prefix(80))")
                #expect(old != nil && (try? LiquidValue(parsing: text, numbers: .nearestDouble)) == old)
            }
            checked += 1
        }
        #expect(checked == corpus.count)
    }

    @available(*, deprecated)
    @Test func deprecatedJSONInitializerForwardsToTheParser() throws {
        for text in [#"{"name":"Ada","roles":["author"]}"#, "[0.5,1,null]"] {
            #expect(try LiquidValue(json: text) == LiquidValue(parsing: text))
        }
        #expect(throws: LiquidJSONError.self) { try LiquidValue(json: "12345678901234567890") }
    }
}
