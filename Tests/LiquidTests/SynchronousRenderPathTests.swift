// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

// LiquidEngine renders on a generated synchronous path unless an application
// filter or host object can be reached. These cases sit on that boundary: a
// filter reached only through a partial, or only through a dynamic name, must
// still run (on the async renderer), and an unused filter must not change output.
private let shout = LiquidFilter("shout") { value, _, _ in
    guard case .string(let text) = value else { return value }
    return .string(text.uppercased() + "!")
}

@Test("Application filters reached only through partials still run")
func applicationFiltersReachedThroughPartialsRun() async throws {
    let engine = try LiquidEngine(filters: [shout])
    let root = try LiquidTemplate("{% render 'card', title: title %}|{% include name %}")
    let card = try LiquidTemplate("{{ title | shout }}")
    let dynamic = try LiquidTemplate("{{ title | shout | downcase }}")
    let parsed = try await engine.render(root, context: ["title": "swift", "name": "dynamic"],
                                         templates: ["card": card, "dynamic": dynamic])
    #expect(parsed == "SWIFT!|swift!")
    let sources = try await engine.render(template: "{% render 'card', title: title %}|{% include name %}",
        context: ["title": "swift", "name": "dynamic"],
        templates: ["card": "{{ title | shout }}", "dynamic": "{{ title | shout | downcase }}"])
    #expect(sources == "SWIFT!|swift!")
}

@Test("An unused application filter leaves output unchanged")
func unusedApplicationFilterLeavesOutputUnchanged() async throws {
    let source = "{% for item in items %}{{ forloop.index }}:{{ item | upcase }}{% unless forloop.last %},{% endunless %}{% endfor %}"
    let context: LiquidObject = ["items": ["a", "b", "c"]]
    let plain = try await LiquidEngine().render(try LiquidTemplate(source), context: context)
    let withFilter = try await LiquidEngine(filters: [shout]).render(try LiquidTemplate(source), context: context)
    #expect(plain == "1:A,2:B,3:C")
    #expect(withFilter == plain)
}
