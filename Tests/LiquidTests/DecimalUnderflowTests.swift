// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

// Float arithmetic goes through Foundation Decimal like Shopify's BigDecimal.
// On Linux, Foundation traps when a product's exponent falls below Decimal's
// range, which terminated the process. Such products stay on the binary path.
@Suite("Decimal exponent underflow")
struct DecimalUnderflowTests {
    @Test func tinyProductsDoNotTerminateTheProcess() async throws {
        let engine = LiquidEngine()
        let context: LiquidObject = ["a": .number(2.4758977470169742e-77), "b": .number(1e-65), "c": .number(1.5e-64), "one": .number(1.5)]
        let source = "{{ a | times: a }}|{{ b | times: b }}|{{ b | times: c }}|{{ a | modulo: one }}|{{ a | plus: a }}"
        let output = try await engine.render(template: source, context: context)
        #expect(output == "6.130069653683728e-154|9.999999999999999e-131|1.5e-129|2.4758977470169742e-77|4.9517954940339485e-77")
    }
}
