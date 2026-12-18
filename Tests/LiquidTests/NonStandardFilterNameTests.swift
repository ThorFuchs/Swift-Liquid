// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
import Testing

// Issue #71: `json`, `slugify`, `raw`, `limit` and `offset` are not Shopify
// Liquid 5.14.0 standard filters. They follow the unknown-filter contract and
// remain available as application filter names.
private let nonStandardNames = ["json", "slugify", "raw", "limit", "offset"]

@Test(arguments: nonStandardNames)
func nonStandardFilterNamesFollowTheUnknownFilterContract(name: String) async throws {
    let source = "[{{ x | \(name) }}][{{ x | \(name): 1 }}]"
    let context: LiquidObject = ["x": "a b"]
    #expect(try await LiquidEngine().render(template: source, context: context) == "[a b][a b]")

    let strict = LiquidEngine(strictFilters: true)
    await #expect(throws: LiquidError.self) { try await strict.render(template: source, context: context) }
    let report = try await strict.renderReport(try strict.compile(source), context: context,
                                               options: .init(policy: .recover, collectMetrics: false))
    #expect(report.output == "[][]")
    #expect(report.diagnostics.count == 2)
    #expect(report.diagnostics.allSatisfy { $0.message.contains(name) })
}

@Test func applicationJSONFilterIsAdmittedAndUsed() async throws {
    let json = LiquidFilter("json") { value, _, _ in
        .string(try JSONWriter().writeString(JSON(value)))
    }
    let engine = try LiquidEngine(filters: [json], strictFilters: true)
    let output = try await engine.render(
        template: "A={{ x | json }} B={{ a | json }} C={{ x | upcase | json }}",
        context: ["x": "hi \"q\"", "a": ["p", 1]]
    )
    #expect(output == #"A="hi \"q\"" B=["p",1] C="HI \"Q\"""#)
}
