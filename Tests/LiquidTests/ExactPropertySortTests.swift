// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Exact property sort")
struct ExactPropertySortTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func mixedIntegerFloatKeysRetainOrder(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let large: LiquidValue = ["k": .integer(9007199254740993), "id": "integer"]
        let rounded: LiquidValue = ["k": .number(9007199254740992.0), "id": "float"]
        let negative: LiquidValue = ["k": .integer(-9007199254740993), "id": "negative-integer"]
        let negativeFloat: LiquidValue = ["k": .number(-9007199254740992.0), "id": "negative-float"]
        let source = "{{ items | sort: 'k' | map: 'id' | join: ',' }}"
        for (items, expected) in [([large, rounded], "float,integer"),
                                  ([rounded, large], "float,integer"),
                                  ([negativeFloat, negative], "negative-integer,negative-float"),
                                  ([negative, negativeFloat], "negative-integer,negative-float")] {
            let result = try await engine.renderWithDiagnostics(LiquidTemplate(source, syntaxMode: mode), context: ["items": .array(items)])
            #expect(result.output == expected, "\(mode): \(items)")
            #expect(result.diagnostics.isEmpty)
        }
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func signedLimitsAndFractions(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let source = "{{ items | sort: 'k' | map: 'id' | join: ',' }}"
        let pairs: [(LiquidValue, LiquidValue, String)] = [
            (["k": .number(9223372036854775808.0), "id": "double"], ["k": .integer(Int64.max), "id": "integer"], "integer,double"),
            (["k": .integer(Int64.min), "id": "integer"], ["k": .number(-9223372036854777856.0), "id": "double"], "double,integer"),
            (["k": .integer(-1), "id": "integer"], ["k": .number(-1.5), "id": "double"], "double,integer"),
            (["k": .number(1.5), "id": "double"], ["k": .integer(1), "id": "integer"], "integer,double")
        ]
        for (first, second, expected) in pairs {
            for items in [[first, second], [second, first]] {
                let result = try await engine.renderWithDiagnostics(LiquidTemplate(source, syntaxMode: mode), context: ["items": .array(items)])
                #expect(result.output == expected)
                #expect(result.diagnostics.isEmpty)
            }
        }
    }

}
