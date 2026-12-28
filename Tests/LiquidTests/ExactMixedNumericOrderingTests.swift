// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@_spi(LiquidTools) @testable import Liquid

@Suite("Exact mixed numeric ordering")
struct ExactMixedNumericOrderingTests {
    // Integral values remain Int64 and floating operands are constructed from their
    // exact IEEE 754 bits, without transporting them through a JSON number.
    @Test func exactBoundariesAndFractions() throws {
        let pairs: [(Int64, UInt64, Int)] = [
            (9_007_199_254_740_991, 0x4340_0000_0000_0000, -1),
            (9_007_199_254_740_992, 0x4340_0000_0000_0000, 0),
            (9_007_199_254_740_993, 0x4340_0000_0000_0000, 1),
            (-9_007_199_254_740_991, 0xc340_0000_0000_0000, 1),
            (-9_007_199_254_740_992, 0xc340_0000_0000_0000, 0),
            (-9_007_199_254_740_993, 0xc340_0000_0000_0000, -1),
            (Int64.max, 0x43e0_0000_0000_0000, -1),
            (Int64.min, 0xc3e0_0000_0000_0000, 0),
            (Int64.min + 1, 0xc3e0_0000_0000_0000, 1),
            (1, 0x3ff8_0000_0000_0000, -1),
            (-1, 0xbff8_0000_0000_0000, 1),
            (0, 0x8000_0000_0000_0000, 0),
            (0, 0x0000_0000_0000_0001, -1),
            (0, 0x8000_0000_0000_0001, 1),
            (Int64.max, 0x7fef_ffff_ffff_ffff, -1),
            (Int64.min, 0xffef_ffff_ffff_ffff, 1),
        ]
        let renderer = Renderer()
        for (integer, bits, expected) in pairs {
            let float = Double(bitPattern: bits)
            #expect(try renderer.compareValues(.integer(integer), .number(float)) == expected, "\(integer), bits \(String(bits, radix: 16))")
            #expect(try renderer.compareValues(.number(float), .integer(integer)) == -expected, "reversed \(integer), bits \(String(bits, radix: 16))")
            #expect(try renderer.isEqual(.integer(integer), .number(float)) == (expected == 0))
        }
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func comparisonOperators(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["i": .integer(9_007_199_254_740_993), "f": .number(Double(bitPattern: 0x4340_0000_0000_0000))]
        for (op, expected) in [("==", "F"), ("!=", "T"), ("<", "F"), ("<=", "F"), (">", "T"), (">=", "T")] {
            let source = "{% if i \(op) f %}T{% else %}F{% endif %}"
            let result = try await engine.renderWithDiagnostics(LiquidTemplate(source, syntaxMode: mode), context: context)
            #expect(result.output == expected, "\(op) in \(mode)")
            #expect(result.diagnostics.isEmpty)
        }
    }

    @Test func hostSequenceExtremaAndSort() async throws {
        let host = LiquidHostObject("seq", sequence: [.integer(9_007_199_254_740_993), .number(9_007_199_254_740_992), .integer(9_007_199_254_740_991)])
        let source = "{{ seq.min }}|{{ seq.max }}|{% for n in seq.sort %}{{ n }},{% endfor %}"
        let result = try await LiquidEngine().render(template: source, hostObjects: [host])
        #expect(result == "9007199254740991|9007199254740993|9007199254740991,9007199254740992.0,9007199254740993,")
    }

    @Test func equalityAndTypeBoundaries() throws {
        let renderer = Renderer()
        #expect(try !renderer.isEqual(true, .integer(1)))
        #expect(try !renderer.isEqual(false, .integer(0)))
        #expect(try !renderer.isEqual("1", .integer(1)))
        #expect(try !renderer.isLess(true, .integer(1)))
        #expect(try !renderer.isGreaterEqual(false, .integer(0)))
        #expect(throws: (any Error).self) { try renderer.compareValues(.integer(1), "1") }
        #expect(try renderer.isEqual([.integer(1), "é"] as RuntimeValue, [1.0, "é"] as RuntimeValue))
        #expect(try !renderer.isEqual([.integer(1), "é"] as RuntimeValue, [1.0, "e\u{301}"] as RuntimeValue))
        #expect(RuntimeEqualityKey.make([.integer(1), "x"] as RuntimeValue) == RuntimeEqualityKey.make([1.0, "x"] as RuntimeValue))
        #expect(Set([RuntimeEqualityKey.make([.integer(1), "x"] as RuntimeValue)!, RuntimeEqualityKey.make([1.0, "x"] as RuntimeValue)!]).count == 1)
    }

    @Test func existingNonFiniteBehavior() throws {
        let renderer = Renderer()
        let positive = RuntimeValue.nonFinite(RuntimeNonFinite(value: .infinity))
        let negative = RuntimeValue.nonFinite(RuntimeNonFinite(value: -.infinity))
        let nan = RuntimeValue.nonFinite(RuntimeNonFinite(value: .nan))
        #expect(try renderer.isGreater(positive, .integer(Int64.max)))
        #expect(try renderer.isLess(negative, .integer(Int64.min)))
        #expect(try !renderer.isLess(nan, .integer(0)))
        #expect(try !renderer.isGreaterEqual(nan, .integer(0)))
        #expect(try !renderer.isEqual(nan, nan))
    }

}
