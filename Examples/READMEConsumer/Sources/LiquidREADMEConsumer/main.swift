// SPDX-License-Identifier: Apache-2.0
// Generated from README Swift fences; regenerate with Scripts/documentation_catalog.py.
import Liquid
import Foundation

@main
struct LiquidREADMEConsumer {
    static func main() async throws {
        do {
            let engine = LiquidEngine()
            let output = try await engine.render(
                template: "Hello, {{ name | upcase }}!",
                context: ["name": "Swift"]
            )
            print(output) // Hello, SWIFT!
        }

        do {
            let engine = LiquidEngine()
            let template = try LiquidTemplate("{% for item in items %}{{ item }} {% endfor %}")
            let output = try await engine.render(template, context: ["items": ["one", "two"]])
            print(output.trimmingCharacters(in: .whitespaces)) // one two
        }

        do {
            let engine = LiquidEngine()
            let template = try engine.compile("Hello, {{ name }}!")
            let report = try await engine.renderReport(
                template, context: ["name": "Ada"],
                options: .init(policy: .recover, collectMetrics: true)
            )
            print(report.output) // Hello, Ada!
        }

        do {
            let output = try await LiquidEngine().render(
                template: "{% render 'card', title: title %}",
                context: ["title": "Swift & Liquid"],
                templates: ["card": "<h2>{{ title | escape }}</h2>"]
            )
            print(output) // <h2>Swift &amp; Liquid</h2>
        }

        do {
            let product = LiquidHostObject("product", properties: [
                LiquidHostProperty("title") { "A Swift guide" }
            ])
            let page = try LiquidTemplate("{{ product.title | escape }}")
            let report = try await LiquidEngine().renderReport(page, options: .init(hostObjects: [product]))
            print(report.output) // A Swift guide
        }

        do {
            let value = try LiquidValue(parsing: #"{"name":"Ada"}"#)
            if case .object(let context) = value {
                let engine = try LiquidEngine(filters: [
                    LiquidFilter("greet") { value, _, _ in
                        guard case .string(let name) = value else {
                            throw LiquidCallbackFailure("Expected a name")
                        }
                        return .string("Hello, " + name)
                    }
                ])
                print(try await engine.render(template: "{{ name | greet | escape }}", context: context)) // Hello, Ada
            }
        }

        do {
            let engine = LiquidEngine()
            let summary = try engine.inspect(template: "{{ user[key] | escape }}{% render 'card' %}")
            print(summary.variableRoots.joined(separator: ",")) // key,user

            let graph = try engine.inspectDependencies(
                template: "{% include 'card' %}",
                templates: ["card": "{% include 'badge' %}"]
            )
            print(graph.nodes.count) // 2
            print(graph.missingReferences.map(\.requestedName).joined(separator: ",")) // badge
        }

        do {
            let greeting = try LiquidTemplate("Hello, {{ name }}!")
            let measured = try await LiquidEngine().renderReport(
                greeting, context: ["name": "Swift"], options: .init(collectMetrics: true)
            )
            print(measured.output) // Hello, Swift!
            print(measured.metrics?.outputBytes ?? 0) // 13
        }
    }
}
