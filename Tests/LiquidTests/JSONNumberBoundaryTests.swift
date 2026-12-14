// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
import Testing

/// WP7: the boundary evidence that ADR-0001 ("Required evidence for 4.0") asks for,
/// beyond the WP2 bridge tests.
@Suite("WP7 JSON number and limit boundaries")
struct JSONNumberBoundaryTests {
    private let policies: [LiquidJSONNumberPolicy] = [.standard, .nearestDouble, .shortestRoundTrip]

    private func value(_ text: String, _ numbers: LiquidJSONNumberPolicy = .standard) throws -> LiquidValue {
        try LiquidValue(parsing: text, numbers: numbers)
    }

    @Test func int64EndpointsAndTheirNeighbours() throws {
        let accepted: [(String, Int64)] = [
            ("9223372036854775807", .max), ("9223372036854775806", .max - 1),
            ("-9223372036854775808", .min), ("-9223372036854775807", .min + 1),
            ("0", 0), ("-1", -1),
        ]
        for policy in policies {
            for (text, expected) in accepted { #expect(try value(text, policy) == .integer(expected)) }
        }
        for text in ["9223372036854775808", "-9223372036854775809", "18446744073709551616"] {
            for policy in [LiquidJSONNumberPolicy.standard, .shortestRoundTrip] {
                let error = #expect(throws: LiquidJSONError.self) { try value("[\(text)]", policy) }
                #expect(error?.pointer == "/0")
            }
            #expect(try value(text, .nearestDouble) == .number(Double(text)!))
        }
    }

    @Test func integersBeyondTwoToThe53StayExact() throws {
        // 2^53 + 1 has no Double spelling; as an Int64 it must not round.
        for (text, expected) in [("9007199254740993", Int64(9_007_199_254_740_993)),
                                 ("-9007199254740993", Int64(-9_007_199_254_740_993)),
                                 ("9007199254740992", Int64(9_007_199_254_740_992))] {
            for policy in policies { #expect(try value(text, policy) == .integer(expected)) }
        }
        #expect(try JSON(value("9007199254740993")) == JSON.parse("9007199254740993"))
    }

    @Test func decimalAndExponentExtremes() throws {
        let cases: [(String, Double)] = [
            ("1.7976931348623157e308", .greatestFiniteMagnitude),
            ("-1.7976931348623157e308", -.greatestFiniteMagnitude),
            ("2.2250738585072014e-308", .leastNormalMagnitude),
            ("5e-324", .leastNonzeroMagnitude),
            ("1e-400", 0), ("0.1", 0.1), ("1E+2", 100), ("100e-2", 1),
        ]
        for (text, expected) in cases {
            #expect(try value(text) == .number(expected), "\(text)")
            #expect(try value(text, .nearestDouble) == .number(expected), "\(text)")
        }
        for text in ["1e309", "-1e309", "1.8e308"] {
            for policy in policies { #expect(throws: LiquidJSONError.self) { try value(text, policy) } }
        }
        // shortestRoundTrip accepts only decimals that a Double spells exactly.
        #expect(try value("0.1", .shortestRoundTrip) == .number(0.1))
        #expect(try value("5e-324", .shortestRoundTrip) == .number(.leastNonzeroMagnitude))
        for text in ["0.10000000000000001", "1e-400", "4.9e-324"] {
            #expect(throws: LiquidJSONError.self) { try value(text, .shortestRoundTrip) }
        }
    }

    @Test func signedZeroAndUnderflowKeepTheirSign() throws {
        for (text, sign) in [("-0.0", FloatingPointSign.minus), ("0.0", .plus), ("-0e0", .minus),
                             ("-1e-400", .minus), ("1e-400", .plus)] {
            guard case .number(let number) = try value(text) else { Issue.record("\(text) is not a Double"); continue }
            #expect(number == 0 && number.sign == sign, "\(text)")
        }
        #expect(try value("-0") == .integer(0))
        guard case .number(let back)? = try? LiquidValue(JSON(value("-0.0"))) else { Issue.record("Lost -0.0"); return }
        #expect(back.sign == .minus)
    }

    @Test func scalarDistinctKeysAreKeptAndExactDuplicatesRejected() throws {
        // "é" (U+00E9) and "e" + U+0301 are different scalar sequences.
        let object = try value(#"{"é":1,"é":2}"#)
        guard case .object(let members) = object else { Issue.record("Expected object"); return }
        #expect(members.entries.map(\.key) == ["\u{e9}", "e\u{301}"])
        let duplicate = #expect(throws: LiquidJSONError.self) { try value(#"{"é":1,"é":2}"#) }
        #expect(duplicate?.message == "Duplicate object key")
    }

    @Test func nestingAndByteLimitsAreEnforced() throws {
        var limits = JSONLimits.balanced
        limits[.maxDepth] = 3
        #expect(throws: Never.self) { try LiquidValue(parsing: "[[[1]]]", limits: limits) }
        let deep = #expect(throws: LiquidJSONError.self) { try LiquidValue(parsing: "[[[[1]]]]", limits: limits) }
        #expect(deep?.message.contains("maxDepth") == true)

        limits = .balanced
        limits[.inputBytes] = 16
        #expect(throws: Never.self) { try LiquidValue(parsing: #"{"a":"01234567"}"#, limits: limits) } // 16 bytes
        let large = #expect(throws: LiquidJSONError.self) { try LiquidValue(parsing: #"{"a":"012345678"}"#, limits: limits) }
        #expect(large?.message.contains("inputBytes") == true)

        limits = .balanced
        limits[.stringBytes] = 4
        #expect(throws: LiquidJSONError.self) { try LiquidValue(parsing: #"["12345"]"#, limits: limits) }
        #expect(try LiquidValue(parsing: #"["1234"]"#, limits: limits) == ["1234"])
    }

    @Test func cancellationStopsParsing() async throws {
        let text = "[" + Array(repeating: "1", count: 200_000).joined(separator: ",") + "]"
        let task = Task { () -> Error? in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try LiquidValue(parsing: text); return nil } catch { return error }
        }
        #expect(await task.value is CancellationError)
        // The same document parses outside a cancelled task.
        #expect(throws: Never.self) { try LiquidValue(parsing: text) }
    }

    @Test func everyLiquidValueCaseRoundTripsUnderEveryPolicy() throws {
        let value: LiquidValue = [
            "null": nil, "true": true, "false": false,
            "integers": [.integer(.min), .integer(.min + 1), -1, 0, 1, .integer(.max - 1), .integer(.max)],
            "doubles": [0.5, -0.25, .number(.leastNonzeroMagnitude), .number(.greatestFiniteMagnitude), 1e21],
            "strings": ["", "\u{0}", "é", "e\u{301}", "😀", "\"/\\"],
            "array": [[], [[]], [nil]], "object": [:],
        ]
        let json = try JSON(value)
        for policy in policies { #expect(try LiquidValue(json, numbers: policy) == value) }
        let text = try JSONWriter(options: .init(numberStyle: .preserved)).writeString(json)
        for policy in policies { #expect(try LiquidValue(parsing: text, numbers: policy) == value) }
    }
}
