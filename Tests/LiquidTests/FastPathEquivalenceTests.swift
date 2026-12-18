// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import Liquid

/// The render fast paths for float arithmetic and ISO dates must give exactly
/// what the general routes give. Each test runs both routes side by side.
@Suite("Fast path equivalence")
struct FastPathEquivalenceTests {
    @Test func exactDecimalArithmeticMatchesFoundationDecimal() {
        let renderer = Renderer()
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 11
        }
        var operands: [Any] = [0.0, -0.0, 0.1, 0.2, 0.3, 1.0, -1.5, 2.675, 1e-05, 1.2345e+20, 1e22, 9007199254740993.0,
                               0.30000000000000004, 123456789.123, 1e-300, 1e300, Int64(0), Int64(3), Int64(-7),
                               Int64.max, Int64.min, "1.5", "abc", "-0.25"]
        for _ in 0..<400 {
            let cents = Double(Int64(next() % 2_000_000) - 1_000_000) / 100
            let scaled = Double(next() % 1_000_000) * pow(10, Double(Int(next() % 40) - 20))
            let ratio = Double(next() % 1_000_000_007) / Double(1 + next() % 999_983)
            operands += [cents, scaled, ratio, Int64(next() % 100_000)]
        }
        var fast = 0
        for (index, left) in operands.enumerated() {
            for right in operands[max(0, index - 6)...min(operands.count - 1, index + 6)] {
                for operation in [Renderer.DecimalOperation.add, .subtract, .multiply] {
                    let l = renderer.numericValue(left) ?? 0, r = renderer.numericValue(right) ?? 0
                    let binary = operation == .add ? l + r : operation == .subtract ? l - r : l * r
                    let expected = renderer.foundationDecimalArithmetic(left, right, operation: operation, binaryResult: binary)
                    let actual = renderer.decimalArithmetic(left, right, operation: operation, binaryResult: binary)
                    #expect(actual?.bitPattern == expected?.bitPattern, "\(left) \(operation) \(right)")
                    if ExactDecimal(liquidOperand: left, numericValue: renderer.numericValue) != nil,
                       ExactDecimal(liquidOperand: right, numericValue: renderer.numericValue) != nil { fast += 1 }
                }
            }
        }
        #expect(fast > 10_000)
    }

    @Test func isoDateFastPathMatchesTheRegexGrammar() throws {
        let dates = ["2026-01-01", "1999-12-31", "0000-01-01", "0099-02-29", "2024-13-40", "9999-00-00"]
        let separators = ["T", "t", " ", "  "]
        let clocks = ["10:00", "23:59:59", "00:00:00.5", "07:08:09.123456789", "24:00:00", "99:99:99"]
        let zones = ["", "Z", "z", " Z", "+05:30", "-08:00", "+0200", "-02", " +05:30", "  -0800"]
        var accepted: [String] = dates
        for date in dates {
            for separator in separators {
                for clock in clocks {
                    for zone in zones { accepted.append(date + separator + clock + zone) }
                }
            }
        }
        for input in accepted {
            let fast = try #require(RubyDateParser.isoFragments(input), "\(input)")
            var parser = try RubyDateParser(input)
            #expect(fast == (try parser.parse()), "\(input)")
        }
        let declined = ["2026-01-01 ", "2026-01-01T10:00:00 ", "2026-1-01", "26-01-01", "2026-01-01T1:00", "2026-01-01T10:00:00.",
                        "2026-01-01T10:00:001", "2026-01-01T10:00:00+5", "2026-01-01T10:00:00+05:3", "2026-01-01T10:00:00 UTC",
                        "2026-01-01T10:00:00Zx", "2026-01-01X10:00", "2026-01-01T10", "+2026-01-01", "2026-01-01T10:00pm",
                        "2026-01-01T10:00:00+05:30:00", "Jan 1 2026", "2026/01/01", ""]
        for input in declined {
            #expect(RubyDateParser.isoFragments(input) == nil, "\(input)")
        }
    }
}
