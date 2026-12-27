// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid

@main
struct Consumer {
    static func main() async throws {
        let engine = LiquidEngine()
        let greeting = try await engine.render(template: "Hello, {{ name | upcase }}!", context: ["name": "Swift"])
        precondition(greeting == "Hello, SWIFT!")
        let template = try LiquidTemplate("{% for item in items %}{{ item }} {% endfor %}")
        let result = try await engine.render(template, context: ["items": ["one", "two"]])
        precondition(result == "one two ")
        let page = try await engine.render(template: "{% render 'card', title: title %}", context: ["title": "Liquid in Swift"],
                                           templates: ["card": "<h2>{{ title | escape }}</h2>"])
        precondition(page == "<h2>Liquid in Swift</h2>")
        let value = try LiquidValue(parsing: #"{"name":"Ada","roles":["author","editor"]}"#)
        guard case .object(let context) = value else { preconditionFailure("Expected context object") }
        let author = try await engine.render(template: "{{ name }}", context: context)
        precondition(author == "Ada")
        let deterministic = LiquidEngine(referenceTime: Date(timeIntervalSince1970: 1_007_044_400))
        let partialDate = try await deterministic.render(template: "{{ 'Aug 31' | date: '%F' }}")
        precondition(partialDate == "2001-08-31")
        let recovered = try await deterministic.renderReport(
            LiquidTemplate("A{% assign b = items | reject: missing %}B"), context: ["items": ["x"]],
            options: LiquidReportOptions(policy: .recover))
        precondition(recovered.output == "AB" && recovered.diagnostics.count == 1)
        precondition(recovered.diagnostics.first?.source?.line == 1)
        let batch = try await renderBatch([LiquidTemplate("Hello, {{ name }}!"), LiquidTemplate("{{ name | upcase }}")],
                                          engine: engine, context: ["name": "Swift"])
        precondition(batch == ["Hello, Swift!", "SWIFT"])
        print("Public consumer examples passed.")
    }

    // The application chooses one concurrent entry for its whole batch loop.
    @concurrent
    private static func renderBatch(_ templates: [LiquidTemplate], engine: LiquidEngine,
                                    context: LiquidObject) async throws -> [String] {
        try Task.checkCancellation()
        var output: [String] = []
        output.reserveCapacity(templates.count)
        for template in templates { output.append(try await engine.render(template, context: context)) }
        try Task.checkCancellation()
        return output
    }
}
