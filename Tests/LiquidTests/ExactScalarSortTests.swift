// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Exact scalar numeric sort")
struct ExactScalarSortTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func mixedIntegersAndFloatsRetainOrder(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        let source = "{{ items | sort | join: ',' }}"
        let cases: [([LiquidValue], String)] = [
            ([.integer(9007199254740993), .number(9007199254740992.0)], "9007199254740992.0,9007199254740993"),
            ([.number(9007199254740992.0), .integer(9007199254740993)], "9007199254740992.0,9007199254740993"),
            ([.number(-9007199254740992.0), .integer(-9007199254740993)], "-9007199254740993,-9007199254740992.0"),
            ([.integer(-9007199254740993), .number(-9007199254740992.0)], "-9007199254740993,-9007199254740992.0"),
            ([.integer(9007199254740993), .integer(9007199254740992)], "9007199254740992,9007199254740993"),
            ([.integer(-9007199254740992), .integer(-9007199254740993)], "-9007199254740993,-9007199254740992")
        ]
        for (items, expected) in cases {
            let result = try await engine.renderWithDiagnostics(LiquidTemplate(source, syntaxMode: mode), context: ["items": .array(items)])
            #expect(result.output == expected)
            #expect(result.diagnostics.isEmpty)
        }
    }
}
