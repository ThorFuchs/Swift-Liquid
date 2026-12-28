// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private func reads(_ source: String, _ context: LiquidObject, partials: [String: String] = [:],
                   filters: [LiquidFilter] = [], limit: Int = 100_000) async throws -> LiquidReadSet {
    let engine = try LiquidEngine(filters: filters)
    let template = try LiquidTemplate(source)
    let composition: LiquidComposition = partials.isEmpty ? .none : .lazySources(partials, resolver: nil)
    let report = try await engine.renderReport(template, context: context,
        options: .init(composition: composition, recordReads: LiquidReadRecording(maxPaths: limit)))
    let plain = try await engine.renderReport(template, context: context, options: .init(composition: composition))
    #expect(report.output.utf8.elementsEqual(plain.output.utf8), "Read recording changed the output")
    #expect(report.origins == nil && plain.reads == nil)
    return try #require(report.reads)
}

private func p(_ root: String, _ steps: LiquidFieldPath.Step...) -> LiquidFieldPath { LiquidFieldPath(root, steps: steps) }

private let site: LiquidObject = [
    "collections": .object(["posts": .array([
        .object(["title": "A", "draft": false, "slug": "a"]),
        .object(["title": "B", "draft": true, "slug": "b"]),
    ])]),
    "page": .object(["title": "Home"]),
]

@Suite("Read sets", .liquidTimeLimit(.minutes(1)))
struct ReadSetTests {
    @Test func loopsRecordTheEnumerationAndEachReadField() async throws {
        let set = try await reads("{% for post in collections.posts %}{{ post.title }}{% endfor %}{{ page.title }}", site)
        #expect(set.enumerations == [p("collections", .key("posts"))])
        #expect(set.values == [p("collections", .key("posts"), .index(0), .key("title")),
                               p("collections", .key("posts"), .index(1), .key("title")),
                               p("page", .key("title"))])
        #expect(set.missing.isEmpty && set.opaque.isEmpty && !set.isTruncated)
    }

    @Test func elementFiltersReadTheWholeCollection() async throws {
        let set = try await reads("""
        {% assign live = collections.posts | where: 'draft', false %}{% for post in live %}{{ post.slug }}{% endfor %}
        """, site)
        #expect(set.values.contains(p("collections", .key("posts"))))
        #expect(set.values.contains(p("collections", .key("posts"), .index(0), .key("slug"))))
    }

    @Test func missingKeysAndRootsAreRecorded() async throws {
        let set = try await reads("{{ page.subtitle }}{% if site.banner %}x{% endif %}{{ page.title.size }}", site)
        #expect(set.missing == [p("page", .key("subtitle")), p("site")])
        #expect(set.enumerations.isEmpty)
    }

    @Test func assignAndPartialArgumentsAreReadWhereUsed() async throws {
        let set = try await reads("{% assign first = collections.posts[0] %}{% render 'card', post: first %}", site,
                                  partials: ["card": "{{ post.title }}"])
        #expect(set.values == [p("collections", .key("posts"), .index(0), .key("title"))])
        #expect(set.partials == ["card"])
    }

    @Test func untakenBranchesAndUnusedPartialsAddNothing() async throws {
        let set = try await reads("{% if false %}{{ page.title }}{% render 'card' %}{% endif %}", site,
                                  partials: ["card": "x"])
        #expect(set.values.isEmpty && set.partials.isEmpty)
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict2])
    func exactRegistryPartialArgumentsKeepTheirPaths(mode: LiquidSyntaxMode) async throws {
        // Exact registries bind partial arguments before loading the partial.
        let source = "{% for post in collections.posts %}{% render 'card', post: post %}{% endfor %}{% include 'head', title: page.title %}"
        let partials = ["card": "[{{ post.title }}]", "head": "<{{ title }}>"]
        let template = try LiquidTemplate(source, syntaxMode: mode)
        let registry = try LiquidTemplateRegistry(partials.map { .init($0.key, .raw($0.value)) })
        let exact = try await LiquidEngine().renderReport(template, context: site, options: .init(
            composition: .exactRegistry(registry, syntaxMode: mode),
            recordOrigins: LiquidOriginRecording(), recordReads: LiquidReadRecording()))
        let lazy = try await LiquidEngine().renderReport(template, context: site, options: .init(
            composition: .lazySources(partials, resolver: nil), recordReads: LiquidReadRecording()))
        #expect(exact.output == "[A][B]<Home>")
        #expect(exact.reads?.values == [p("collections", .key("posts"), .index(0), .key("title")),
                                        p("collections", .key("posts"), .index(1), .key("title")),
                                        p("page", .key("title"))])
        #expect(exact.reads?.values == lazy.reads?.values)
        let named = exact.origins?.segments.compactMap { segment -> LiquidFieldPath? in
            if case .value(let path) = segment.inputs { return path }
            return nil
        }
        #expect(named == [p("collections", .key("posts"), .index(0), .key("title")),
                          p("collections", .key("posts"), .index(1), .key("title")),
                          p("page", .key("title"))])
    }

    @Test func referenceTimeAndOpaqueFiltersAreFlagged() async throws {
        let shout = LiquidFilter("shout") { input, _, _ in input }
        let declared = LiquidFilter("same", origin: .passthrough) { input, _, _ in input }
        let set = try await reads("{{ 'now' | date: '%Y' | size }}{{ page.title | shout | same }}", site, filters: [shout, declared])
        #expect(set.readsReferenceTime)
        #expect(set.opaque == [.filter("shout")])
        #expect(set.values == [p("page", .key("title"))])
    }

    @Test func limitMarksTheSetTruncated() async throws {
        let set = try await reads("{% for post in collections.posts %}{{ post.title }}{{ post.slug }}{% endfor %}", site, limit: 2)
        #expect(set.isTruncated)
        #expect(set.values.count + set.enumerations.count + set.missing.count == 2)
    }

    @Test func filterContextReadsCountAndBoundNamesDoNot() async throws {
        let keep = LiquidFilter(contextual: "keep_where") { input, arguments, context in
            let condition = try context.prepareCondition(try arguments.string(0))
            var kept: [LiquidValue] = []
            for item in input.arrayValue ?? [] {
                if try await context.evaluate(condition, binding: ["item": item]) == .bool(true) { kept.append(item) }
            }
            _ = try await context.value(at: ["page", "title"])
            return .array(kept)
        }
        let set = try await reads("{{ collections.posts | keep_where: 'item.draft == false and page.ok' | size }}",
                                  site, filters: [keep])
        #expect(set.values.contains(p("page", .key("title"))))
        #expect(set.missing.contains(p("page", .key("ok"))))
        #expect(!set.values.contains { $0.root == "item" } && !set.missing.contains { $0.root == "item" })
        #expect(!set.readsReferenceTime)
    }

    @Test func filterContextReferenceTimeIsARead() async throws {
        let stamp = LiquidFilter(contextual: "stamp") { _, _, context in
            .string(context.referenceTime.timeIntervalSince1970 > 0 ? "now" : "never")
        }
        let set = try await reads("{{ 1 | stamp }}", [:], filters: [stamp])
        #expect(set.readsReferenceTime)
    }
}
