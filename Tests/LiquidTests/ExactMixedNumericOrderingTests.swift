// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import Liquid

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
            #expect(try renderer.compareValues(integer, float) == expected, "\(integer), bits \(String(bits, radix: 16))")
            #expect(try renderer.compareValues(float, integer) == -expected, "reversed \(integer), bits \(String(bits, radix: 16))")
            #expect(try renderer.isEqual(integer, float) == (expected == 0))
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
        #expect(try !renderer.isEqual(true, Int64(1)))
        #expect(try !renderer.isEqual(false, Int64(0)))
        #expect(try !renderer.isEqual("1", Int64(1)))
        #expect(try !renderer.isLess(true, Int64(1)))
        #expect(try !renderer.isGreaterEqual(false, Int64(0)))
        #expect(throws: (any Error).self) { try renderer.compareValues(Int64(1), "1") }
        #expect(try renderer.isEqual([Int64(1), "é"] as [Any], [1.0, "é"] as [Any]))
        #expect(try !renderer.isEqual([Int64(1), "é"] as [Any], [1.0, "e\u{301}"] as [Any]))
        #expect(RuntimeEqualityKey.make([Int64(1), "x"] as [Any]) == RuntimeEqualityKey.make([1.0, "x"] as [Any]))
        #expect(Set([RuntimeEqualityKey.make([Int64(1), "x"] as [Any])!, RuntimeEqualityKey.make([1.0, "x"] as [Any])!]).count == 1)
    }

    @Test func existingNonFiniteBehavior() throws {
        let renderer = Renderer()
        let positive = RuntimeNonFinite(value: .infinity)
        let negative = RuntimeNonFinite(value: -.infinity)
        let nan = RuntimeNonFinite(value: .nan)
        #expect(try renderer.isGreater(positive, Int64.max))
        #expect(try renderer.isLess(negative, Int64.min))
        #expect(try !renderer.isLess(nan, Int64(0)))
        #expect(try !renderer.isGreaterEqual(nan, Int64(0)))
        #expect(try !renderer.isEqual(nan, nan))
    }

}
