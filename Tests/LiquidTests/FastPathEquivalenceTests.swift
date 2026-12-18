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
        var operands: [RuntimeValue] = [0.0, -0.0, 0.1, 0.2, 0.3, 1.0, -1.5, 2.675, 1e-05, 1.2345e+20, 1e22, 9007199254740993.0,
                               0.30000000000000004, 123456789.123, 1e-300, 1e300, .integer(0), .integer(3), .integer(-7),
                               .integer(Int64.max), .integer(Int64.min), "1.5", "abc", "-0.25"]
        for _ in 0..<400 {
            let cents = Double(Int64(next() % 2_000_000) - 1_000_000) / 100
            let scaled = Double(next() % 1_000_000) * pow(10, Double(Int(next() % 40) - 20))
            let ratio = Double(next() % 1_000_000_007) / Double(1 + next() % 999_983)
            operands += [.number(cents), .number(scaled), .number(ratio), .integer(Int64(next() % 100_000))]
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

    @Test func truncateFiltersMatchTheScalarReference() {
        // The scalar-by-scalar implementations these filters had before.
        func referenceTruncate(_ str: String, length: Int64, ending: String) -> String {
            if Int64(str.unicodeScalars.count) <= length { return str }
            let endingLength = Int64(ending.unicodeScalars.count)
            let truncateLength = Int(length > endingLength ? length - endingLength : 0)
            return String(String.UnicodeScalarView(str.unicodeScalars.prefix(truncateLength))) + ending
        }
        func referenceWords(_ str: String, count: Int64, ending: String) -> String {
            let words = str.unicodeScalars.split(omittingEmptySubsequences: true) { [9, 10, 11, 12, 13, 32].contains($0.value) }
            if Int64(words.count) <= count { return str }
            return words.prefix(Int(count)).map { String(String.UnicodeScalarView($0)) }.joined(separator: " ") + ending
        }
        let renderer = Renderer()
        let inputs = ["", "a", "hello world", "  lead and trail  ", "tab\tsep\nlines\r\nand\u{0B}vt\u{0C}ff",
                      "e\u{301}tude cafe\u{301} \u{301}mark", "🇩🇪 flag 👩‍👩‍👧 family", "non\u{00A0}breaking\u{2003}em space",
                      String(repeating: "lorem ipsum ", count: 40), "x\u{301}\u{302}\u{303}y"]
        for input in inputs {
            for limit in [Int64(-5), -1, 0, 1, 2, 3, 5, 8, 13, 50, 1_000] {
                for ending in ["...", "", "…", "e\u{301}"] {
                    #expect(renderer.truncateString(input, length: limit, ending: ending).utf8.elementsEqual(
                        referenceTruncate(input, length: limit, ending: ending).utf8), "\(input) \(limit)")
                    if limit >= 1 {
                        #expect(renderer.truncateWords(input, count: limit, ending: ending).utf8.elementsEqual(
                            referenceWords(input, count: limit, ending: ending).utf8), "\(input) \(limit)")
                    }
                }
            }
        }
    }

    @Test func literalSearchMatchesFoundationLiteralSearch() {
        let samples = ["", "a", "aaa", "aaaa", "abcabc", "e\u{301}e", "é e\u{301}", "😀a😀", "日本語の日本", "x\ny\r\nz",
                       "<p>Tag</p><p>", "ab\u{0}ab", "ﬁ fi", "a\u{301}\u{301}a"]
        let needles = ["a", "aa", "abc", "e", "\u{301}", "é", "😀", "日本", "\n", "\r\n", "<p>", "\u{0}", "fi", "zz"]
        for text in samples {
            for needle in needles {
                #expect(literalReplacingOccurrences(in: text, of: needle, with: "[x]")
                        == text.replacingOccurrences(of: needle, with: "[x]", options: .literal), "\(text) / \(needle)")
                #expect(literalContains(text, needle) == (text.range(of: needle, options: .literal) != nil), "\(text) / \(needle)")
            }
            #expect(literalContains(text, "") == (text.range(of: "", options: .literal) != nil))
        }
    }

    @Test func typedRuntimeKeepsTheUntypedFallbacks() {
        // Reflection, type names and descriptions are part of a few error
        // messages and lookups; the typed value must reproduce the boxed form.
        let range = RuntimeValue.range(RuntimeRange(start: 1, end: 3))
        #expect(range.reflectedChild("start")?.int64Value == 1)
        #expect(range.legacyTypeName == "RuntimeRange")
        #expect(RuntimeValue.string("abc").reflectedChild("count") == nil)
        #expect(RuntimeValue.array([1, "x"]).legacyTypeName == "Array<Any>")
        #expect(RuntimeValue.record(["k": 1]).legacyTypeName == "Dictionary<String, Any>")
        #expect(RuntimeValue.object(RuntimeObject(uniqueKeysWithValues: [("k", 1)])).legacyTypeName == "RuntimeObject")
        #expect(RuntimeValue.null.legacyTypeName == "NSNull")
        let safe = RuntimeValue.safeHTML(SafeHTML("<b>"))
        #expect(safe.reflectedChild("value")?.stringValue == "<b>")
    }

    @Test func smallAndLargeObjectsFindTheSameKeys() {
        // Small objects are searched linearly, larger ones through a hash index.
        for size in [0, 1, 8, 9, 40] {
            let pairs = (0..<size).map { ("k\($0)", RuntimeValue.integer(Int64($0))) } + [("e\u{301}", "decomposed")]
            let object = RuntimeObject(uniqueKeysWithValues: pairs)
            for index in 0..<size { #expect(object["k\(index)"]?.int64Value == Int64(index)) }
            #expect(object["e\u{301}"]?.stringValue == "decomposed")
            #expect(object["é"] == nil)
            #expect(object["missing"] == nil)
        }
    }
}
