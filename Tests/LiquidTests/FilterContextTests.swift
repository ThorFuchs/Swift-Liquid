// SPDX-License-Identifier: Apache-2.0
import Foundation
@_spi(LiquidTools) import Liquid
import Testing

/// Keeps values a filter saw, for assertions after the render.
private final class Seen<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []
    func add(_ value: Value) { lock.lock(); stored.append(value); lock.unlock() }
    var values: [Value] { lock.lock(); defer { lock.unlock() }; return stored }
}

/// A `where_exp`-shaped filter: keeps items for which the condition holds.
private let whereExp = LiquidFilter(contextual: "where_exp") { input, arguments, context in
    let name = try arguments.string(0)
    let condition = try context.prepareCondition(try arguments.string(1))
    try arguments.rejectExtraPositional(beyond: 2)
    var kept: [LiquidValue] = []
    for item in input.arrayValue ?? [] {
        if try await context.evaluate(condition, binding: [name: item]) == .bool(true) { kept.append(item) }
    }
    return .array(kept)
}

/// A `group_by_exp`-shaped filter: group names come from a value expression.
private let groupByExp = LiquidFilter(contextual: "group_by_exp") { input, arguments, context in
    let name = try arguments.string(0)
    let expression = try context.prepareExpression(try arguments.string(1))
    var order: [String] = []
    var groups: [String: [LiquidValue]] = [:]
    for item in input.arrayValue ?? [] {
        let key: String
        switch try await context.evaluate(expression, binding: [name: item]) {
        case .string(let text): key = text
        case .integer(let number): key = String(number)
        default: key = ""
        }
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(item)
    }
    return .array(order.map { .object(["name": .string($0), "items": .array(groups[$0]!)]) })
}

private let books: LiquidObject = [
    "books": .array([
        .object(["title": "Alpha", "year": 1994, "tags": .array(["a", "b"])]),
        .object(["title": "Beta", "year": 2004, "tags": .array(["b"])]),
        .object(["title": "Gamma", "year": 2011, "tags": .array([])]),
        .object(["title": "Delta", "year": 2017, "tags": .array(["a"])]),
    ]),
    "minimum": 2005,
]

@Suite("Filter context")
struct FilterContextTests {
    @Test("Conditions see bindings, outer variables, and/or and contains")
    func conditions() async throws {
        let engine = try LiquidEngine(filters: [whereExp])
        func titles(_ condition: String) async throws -> String {
            try await engine.render(template: "{{ books | where_exp: 'book', '\(condition)' | map: 'title' | join: ',' }}",
                                    context: books)
        }
        #expect(try await titles("book.year > 2000") == "Beta,Gamma,Delta")
        #expect(try await titles("book.year >= minimum") == "Gamma,Delta")
        #expect(try await titles("book.year < 2000 or book.year > 2015") == "Alpha,Delta")
        #expect(try await titles("book.year > 2000 and book.tags contains \"b\"") == "Beta")
        #expect(try await titles("book.tags.first") == "Alpha,Beta,Delta")
    }

    @Test("Value expressions run filters and leave the scope unchanged")
    func valueExpressions() async throws {
        let engine = try LiquidEngine(filters: [groupByExp])
        let source = """
        {% assign groups = books | group_by_exp: 'book', 'book.year | divided_by: 10 | times: 10' %}\
        {% for group in groups %}{{ group.name }}:{{ group.items | map: 'title' | join: '+' }};{% endfor %}[{{ book }}]
        """
        #expect(try await engine.render(template: source, context: books)
            == "1990:Alpha;2000:Beta;2010:Gamma+Delta;[]")
    }

    @Test("Paths read the scope; dynamic steps are refused")
    func pathReads() async throws {
        let seen = Seen<LiquidValue>()
        let probe = LiquidFilter(contextual: "probe") { input, _, context in
            seen.add(try await context.value(at: ["site", "title"]))
            seen.add(try await context.value(at: LiquidFieldPath("books", .index(-1), .key("title"))))
            seen.add(try await context.value(at: ["missing", "key"]))
            do {
                _ = try await context.value(at: LiquidFieldPath("books", .dynamic))
                Issue.record("dynamic path was read")
            } catch let failure as LiquidCallbackFailure {
                seen.add(.string(failure.message))
            }
            return input
        }
        var context = books
        context = LiquidObject(context.entries + [.init("site", .object(["title": "Shelf"]))])
        let output = try await LiquidEngine(filters: [probe]).render(template: "{{ 1 | probe }}", context: context)
        #expect(output == "1")
        #expect(seen.values == ["Shelf", "Delta", .null, "cannot read 'books[*]': it has a dynamic step"])
    }

    @Test("templateName names the current partial")
    func templateName() async throws {
        let seen = Seen<String>()
        let name = LiquidFilter(contextual: "template_name") { _, _, context in
            seen.add(context.templateName ?? "<root>")
            return .string(context.templateName ?? "<root>")
        }
        let engine = try LiquidEngine(filters: [name])
        let output = try await engine.render(template: "{{ '' | template_name }}|{% render 'card' %}|{% include 'note' %}",
                                             templates: ["card": "{{ '' | template_name }}", "note": "{{ '' | template_name }}"])
        #expect(output == "<root>|card|note")
        #expect(seen.values == ["<root>", "card", "note"])
    }

    @Test("Expressions must be exactly one expression or condition")
    func invalidExpressions() async throws {
        let engine = try LiquidEngine(filters: [whereExp, groupByExp])
        let injected = "book %}{% assign leaked = 1 %}{% if book"
        await #expect(throws: LiquidError.self) {
            _ = try await engine.render(template: "{{ books | where_exp: 'book', '\(injected)' }}", context: books)
        }
        let diagnostics = try await engine.renderWithDiagnostics(
            template: "a{{ books | where_exp: 'book', '\(injected)' }}b{{ books | group_by_exp: 'b', 'b }}{{ x' }}c",
            context: books)
        #expect(diagnostics.output.hasPrefix("a"))
        #expect(diagnostics.diagnostics.count == 2)
        #expect(diagnostics.diagnostics.allSatisfy { $0.message.contains("failed: invalid ") }, "\(diagnostics.diagnostics.map(\.message))")
    }

    @Test("A context is unusable after its call returns")
    func contextLifetime() async throws {
        let kept = Seen<LiquidFilterContextBox>()
        let keep = LiquidFilter(contextual: "keep") { input, _, context in
            kept.add(LiquidFilterContextBox(context))
            return input
        }
        _ = try await LiquidEngine(filters: [keep]).render(template: "{{ 1 | keep }}")
        let context = try #require(kept.values.first).context
        await #expect(throws: LiquidError.self) { _ = try await context.value(at: ["x"]) }
        #expect(throws: LiquidError.self) { _ = try context.prepareExpression("x") }
    }

    @Test("Context properties describe the render")
    func properties() async throws {
        let seen = Seen<String>()
        let reference = Date(timeIntervalSince1970: 86_400)
        let describe = LiquidFilter(contextual: "describe") { input, _, context in
            seen.add("\(context.referenceTime == reference) \(context.syntaxMode) \(context.extensionProfile.name) "
                + "\(context.limits == .default) \(context.isRecordingOrigins) \(context.argumentOrigins.count)")
            return input
        }
        let engine = try LiquidEngine(filters: [describe], referenceTime: reference)
        let template = try LiquidTemplate("{{ 1 | describe }}", syntaxMode: .strict)
        _ = try await engine.render(template)
        #expect(seen.values == ["true strict standard true false 0"])
    }

    @Test("Recorded origins reach the filter")
    func origins() async throws {
        let seen = Seen<[LiquidValueOrigin]>()
        let probe = LiquidFilter(contextual: "probe", origin: .passthrough) { input, _, context in
            seen.add([context.inputOrigin] + context.argumentOrigins)
            return input
        }
        let engine = try LiquidEngine(filters: [probe])
        let template = try LiquidTemplate("{{ page.tags | probe: site.title, label: 'x' }}")
        let context: LiquidObject = ["page": .object(["tags": .array(["a"])]), "site": .object(["title": "S"])]
        _ = try await engine.renderReport(template, context: context,
                                          options: LiquidReportOptions(recordOrigins: LiquidOriginRecording()))
        #expect(seen.values == [[.path(LiquidFieldPath("page", .key("tags"))),
                                 .path(LiquidFieldPath("site", .key("title"))), .none]])
    }
}

/// Smuggles a context out of its call to test that it is invalidated.
private struct LiquidFilterContextBox: @unchecked Sendable {
    let context: LiquidFilterContext
    init(_ context: LiquidFilterContext) { self.context = context }
}
