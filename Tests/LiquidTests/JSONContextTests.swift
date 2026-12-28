// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
@_spi(LiquidTools) import Liquid
import Testing

private struct Author: Encodable { let name: String; let books: Int; let rating: Double; let tags: [String] }
private struct Page: Encodable { let title: String; let author: Author; let draft: Bool; let views: Int64 }

@Suite("WP3 JSON contexts, Encodable bridge and site environments")
struct JSONContextTests {
    @Test func encodableModelsRenderAsPublicConsumersWould() async throws {
        let page = Page(title: "Ada", author: .init(name: "Lovelace", books: 2, rating: 4.5, tags: ["math", "poetry"]),
                        draft: false, views: 3_000_000_000)
        let context = try LiquidObject(encoding: page)
        #expect(context.entries.map(\.key) == ["title", "author", "draft", "views"])
        let output = try await LiquidEngine().render(
            template: "{{ title }} by {{ author.name }} ({{ author.books | plus: 1 }}, {{ author.rating }}) {{ author.tags | join: '+' }} {{ views | plus: 1 }} {% unless draft %}live{% endunless %}",
            context: context)
        #expect(output == "Ada by Lovelace (3, 4.5) math+poetry 3000000001 live")
        #expect(try LiquidValue(encoding: [1, 2]) == [1, 2])
        #expect(try LiquidValue(encoding: 2.0) == .number(2.0))
        let error = #expect(throws: LiquidJSONError.self) { try LiquidObject(encoding: ["a", "b"]) }
        #expect(error?.pointer == "")
        #expect(throws: (any Error).self) { try LiquidValue(encoding: Double.nan) }
    }

    @Test func jsonObjectContextsRenderAndCanBeReused() async throws {
        guard case .object(let json) = try JSON.parse(#"{"site":{"title":"Notes","pages":[{"t":"A","n":1},{"t":"B","n":2.5}]}}"#) else {
            Issue.record("Expected object"); return
        }
        let context = try LiquidObject(json)
        let engine = LiquidEngine()
        let template = try LiquidTemplate("{{ site.title }}:{% for p in site.pages %} {{ p.t }}={{ p.n | times: 2 }}{% endfor %}")
        for _ in 0..<3 { #expect(try await engine.render(template, context: context) == "Notes: A=2 B=5.0") }
        guard case .object(let rejected) = try JSON.parse(#"{"a":{"big":99999999999999999999}}"#) else { return }
        let error = #expect(throws: LiquidJSONError.self) { try LiquidObject(rejected) }
        #expect(error?.pointer == "/a/big")
        #expect(try LiquidObject(rejected, numbers: .nearestDouble)["a"] != nil)
    }

    @Test func shortestRoundTripRejectsDecimalsThatADoubleCannotSpell() throws {
        #expect(try LiquidValue(parsing: "[0.1,2.5,1E2,7]", numbers: .shortestRoundTrip) == [0.1, 2.5, 100.0, 7])
        let error = #expect(throws: LiquidJSONError.self) {
            try LiquidValue(parsing: #"{"x":[0.10000000000000000001]}"#, numbers: .shortestRoundTrip)
        }
        #expect(error?.pointer == "/x/0")
        #expect(try LiquidValue(parsing: "0.10000000000000000001") == .number(0.1))
        #expect(LiquidJSONNumberPolicy.shortestRoundTrip.description == "shortestRoundTrip")
    }

    @Test func systemEnvironmentAdmitsJSONRootsWithoutWrappers() async throws {
        guard case .object(let json) = try JSON.parse(#"{"site":{"title":"Notes"},"count":3}"#) else { return }
        let environment = try LiquidSystemEnvironment(json)
        #expect(environment.entries.map(\.name) == ["site", "count"])
        let template = try LiquidTemplate("{{ site.title }}/{{ count }}", extensionProfile: .closedSystemV1)
        let output = try await LiquidEngine().render(template, environment: environment, registry: LiquidTemplateRegistry([]))
        #expect(output == "Notes/3")
        guard case .object(let rejected) = try JSON.parse(#"{"site":{"n":[1,123456789012345678901]}}"#) else { return }
        let error = #expect(throws: LiquidJSONError.self) { try LiquidSystemEnvironment(rejected) }
        #expect(error?.pointer == "/site/n/1")
        #expect(throws: LiquidSystemEnvironment.AdmissionError.limitExceeded("systemNodes")) {
            try LiquidSystemEnvironment(json, limits: .init(nodes: 1))
        }
    }

    /// A content site the size the Content Collections adapter produces: 1,000 entries,
    /// each with a decorated Markdown body (plain + HTML), listed once in its
    /// collection and again in three views.
    private func site(entries count: Int) throws -> [LiquidSystemValue.Entry] {
        let html = try LiquidSystemPolicyIdentity(role: "content", bytes: Array(repeating: 7, count: 32), context: .htmlFlowFragmentV1)
        let markdown = String(repeating: "Lorem *ipsum* dolor sit amet. ", count: 140)
        let rendered = String(repeating: "<p>Lorem <em>ipsum</em> dolor sit amet.</p>", count: 140)
        let entries: [LiquidSystemValue] = (0..<count).map { index in
            .decorated(.init(primary: .object([
                .init("id", .ordinary(.string("entry-\(index)"))),
                .init("title", .ordinary(.string("Entry number \(index)"))),
                .init("source", .ordinary(.string("posts/entry-\(index).md"))),
                .init("date", .ordinary(.string("2026-12-14"))),
                .init("tags", .ordinary(["swift", "liquid", "content", "site"])),
                .init("data", .ordinary(["weight": .integer(Int64(index)), "draft": false, "rating": 4.5])),
                .init("body", .decorated(.init(primary: .ordinary(.string(markdown)), plain: .qualified(markdown),
                                               html: .qualified(rendered, html)))),
            ])))
        }
        let views = ["recent", "byTag", "featured"].map { LiquidSystemValue.Entry($0, .array(entries)) }
        return [.init("collections", .object([.init("posts", .array(entries))])), .init("views", .object(views))]
    }

    @Test func siteProfileAdmitsAThousandEntrySiteThatTheDefaultRejects() async throws {
        let entries = try site(entries: 1_000)
        #expect(throws: LiquidSystemEnvironment.AdmissionError.self) { try LiquidSystemEnvironment(entries) }
        let environment = try LiquidSystemEnvironment(entries, limits: .site)
        let template = try LiquidTemplate("{{ views.featured.size }} {{ collections.posts.last.title }} {{ views.byTag[999].id }}",
                                          extensionProfile: .closedSystemV1)
        let output = try await LiquidEngine().render(template, environment: environment, registry: LiquidTemplateRegistry([]))
        #expect(output == "1000 Entry number 999 entry-999")
        // Headroom: twice the size still fits both profiles; the default render budget does not.
        let large = try LiquidSystemEnvironment(try site(entries: 2_000), limits: .site)
        let plain = try LiquidTemplate("x", extensionProfile: .closedSystemV1)
        let exhausted = await #expect(throws: LiquidError.self) {
            try await LiquidEngine().render(plain, environment: large, registry: LiquidTemplateRegistry([]))
        }
        #expect(exhausted.map { String(describing: $0).contains("contextValues") } == true)
        let index = try LiquidTemplate("{% for p in views.recent %}{{ p.id }},{% endfor %}", extensionProfile: .closedSystemV1)
        let listed = try await LiquidEngine(limits: .site).render(index, environment: large, registry: LiquidTemplateRegistry([]))
        #expect(listed.hasPrefix("entry-0,entry-1,") && listed.hasSuffix("entry-1999,"))
    }
}
