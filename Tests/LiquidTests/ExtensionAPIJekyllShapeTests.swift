// SPDX-License-Identifier: Apache-2.0
//
// Jekyll-shaped acceptance cases for the 4.1 extension API (ADR 0004): an
// `include` replacement with shared scope, and expression filters. Expected
// outputs match Jekyll 4.4.1 for the same templates and includes.
import Foundation
import Liquid
import Testing

private let include = LiquidTag.inline("include", markup: .partialReference) { call in
    guard let name = call.partialName else { throw LiquidTagFailure("missing partial") }
    return try await call.renderPartial(name, assigning: ["include": .object(call.arguments.named)], scope: .shared)
}

private func expressionFilter(_ name: String, _ body: @escaping @Sendable ([LiquidValue], [LiquidValue]) -> LiquidValue) -> LiquidFilter {
    LiquidFilter(contextual: name) { input, arguments, context in
        let variable = try arguments.string(0)
        let condition = try context.prepareCondition(try arguments.string(1))
        let items = input.arrayValue ?? []
        var matches: [LiquidValue] = []
        for item in items where try await context.evaluate(condition, binding: [variable: item]) == .bool(true) {
            matches.append(item)
        }
        return body(items, matches)
    }
}

private let whereExp = expressionFilter("where_exp") { _, matches in .array(matches) }
private let findExp = expressionFilter("find_exp") { _, matches in matches.first ?? .null }

private let groupByExp = LiquidFilter(contextual: "group_by_exp") { input, arguments, context in
    let variable = try arguments.string(0)
    let expression = try context.prepareExpression(try arguments.string(1))
    var keys: [LiquidValue] = []
    var groups: [[LiquidValue]] = []
    for item in input.arrayValue ?? [] {
        let key = try await context.evaluate(expression, binding: [variable: item])
        if let index = keys.firstIndex(of: key) { groups[index].append(item) } else { keys.append(key); groups.append([item]) }
    }
    return .array(zip(keys, groups).map { .object(["name": $0, "items": .array($1), "size": .integer(Int64($1.count))]) })
}

private let includes = [
    "assign.html": "{% assign leaked = \"from include\" %}inner:{{ leaked }}",
    "greet.html": "Hello {{ include.name | default: \"nobody\" }}!",
    "nested.html": "[{% include greet.html name=include.who %}]",
    "page.html": "{{ page.title }}|{{ include.x }}",
]

private let people: LiquidValue = .array([
    .object(["name": "Ada", "role": "admin", "age": 36]),
    .object(["name": "Bob", "age": 30]),
    .object(["name": "Linus", "role": "dev", "age": 28]),
    .object(["name": "Grace", "role": "admin", "age": 45]),
])

private func render(_ source: String, page: LiquidObject = [:]) async throws -> String {
    let profile = try LiquidExtensionProfile(name: "jekyll.shape", filters: [whereExp, findExp, groupByExp],
                                             tags: [include], replacingStandardTags: ["include"])
    let template = try LiquidTemplate(source, extensionProfile: profile)
    let partials = try includes.mapValues { try LiquidTemplate($0, extensionProfile: profile) }
    return try await LiquidEngine().render(template, context: [
        "page": .object(page), "site": .object(["data": .object(["people": people])]),
    ], templates: partials)
}

@Suite("Extension API: Jekyll-shaped cases")
struct ExtensionAPIJekyllShapeTests {
    @Test("include with parameters, dynamic names, nesting and shared scope")
    func includeCases() async throws {
        #expect(try await render("{% include greet.html %}") == "Hello nobody!")
        #expect(try await render("{% include greet.html name=\"World\" %}") == "Hello World!")
        #expect(try await render("{% include greet.html name='World' %}") == "Hello World!")
        #expect(try await render("{% include greet.html name=page.title %}", page: ["title": "Page"]) == "Hello Page!")
        #expect(try await render("{% include {{ page.which }} name=\"dyn\" %}", page: ["which": "greet.html"]) == "Hello dyn!")
        #expect(try await render("{% assign f = \"greet\" %}{% include {{ f }}.html %}") == "Hello nobody!")
        #expect(try await render("{% include nested.html who=\"Nested\" %}") == "[Hello Nested!]")
        #expect(try await render("{% include page.html x=\"1\" %}", page: ["title": "T"]) == "T|1")
        #expect(try await render("{% include assign.html %}|outer:{{ leaked }}") == "inner:from include|outer:from include")
        #expect(try await render("{% include greet.html name=\"A\" %}{% include greet.html %}") == "Hello A!Hello nobody!")
        #expect(try await render("a {%- include greet.html name=\"x\" -%} b") == "aHello x!b")
    }

    @Test("where_exp, find_exp and group_by_exp")
    func expressionCases() async throws {
        func names(_ condition: String, prefix: String = "") async throws -> String {
            try await render(prefix + "{{ site.data.people | where_exp: \"p\", \"\(condition)\" | map: \"name\" | join: \",\" }}")
        }
        #expect(try await names("p.age > 30") == "Ada,Grace")
        #expect(try await names("p.role == 'admin' and p.age < 40 or p.name == 'Bob'") == "Ada")
        #expect(try await names("p.name contains 'a'") == "Ada,Grace")
        #expect(try await names("p.age >= min", prefix: "{% assign min = 40 %}") == "Grace")
        #expect(try await names("p.role") == "Ada,Linus,Grace")
        #expect(try await render("{% assign p = site.data.people | find_exp: \"p\", \"p.age < 30\" %}{{ p.name }}:{{ p.age }}")
            == "Linus:28")
        #expect(try await render("{% assign groups = site.data.people | group_by_exp: \"p\", \"p.age | divided_by: 10 | times: 10\" %}"
            + "{% for g in groups %}{{ g.name }}={{ g.items | map: 'name' | join: '+' }}/{{ g.size }};{% endfor %}")
            == "30=Ada+Bob/2;20=Linus/1;40=Grace/1;")
    }
}
