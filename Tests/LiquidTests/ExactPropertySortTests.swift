// SPDX-License-Identifier: Apache-2.0
import Liquid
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
}
