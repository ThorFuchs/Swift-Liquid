// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid
import Testing

private let base = "<title>{% block title %}Site{% endblock %}</title>{% block %}{% endblock %}"
private let card = "[{% block header %}{{ title }}{% endblock %}|{% block %}{% endblock %}]"

private func report(_ page: String, partials: [String: String], context: LiquidObject,
                    reads: Bool = false) async throws -> LiquidRenderReport {
    let template = try LiquidTemplate(page, extensionProfile: .layouts)
    let options = LiquidReportOptions(composition: .lazySources(partials, resolver: nil),
                                      recordOrigins: LiquidOriginRecording(),
                                      recordReads: reads ? LiquidReadRecording() : nil)
    return try await LiquidEngine().renderReport(template, context: context, options: options)
}

/// Each segment as its output text, source template and inputs.
private func segments(_ report: LiquidRenderReport) throws -> [(text: String, template: LiquidSourceID?, inputs: LiquidSegmentInputs)] {
    let bytes = Array(report.output.utf8)
    return try #require(report.origins).segments.map {
        (String(decoding: bytes[$0.output], as: UTF8.self), $0.source?.template, $0.inputs)
    }
}

private let entry: LiquidObject = ["entry": .object(["title": "T", "x": "X", "y": "Y"])]
private func path(_ key: String) -> LiquidFieldPath { LiquidFieldPath("entry", .key(key)) }

@Suite("Layout output origins")
struct LayoutOriginTests {
    @Test("A page with a layout keeps one segment per output piece")
    func layoutSegments() async throws {
        let result = try await report("{% layout 'base' %}{% block title %}{{ entry.title }}{% endblock %}<h1>{{ entry.x }}</h1>",
                                      partials: ["base": base], context: entry)
        #expect(result.output == "<title>T</title><h1>X</h1>")
        let pieces = try segments(result)
        #expect(pieces.map(\.text) == ["<title>", "T", "</title>", "<h1>", "X", "</h1>"])
        #expect(pieces.map(\.template) == [.partial("base"), .root, .partial("base"), .root, .root, .root])
        #expect(pieces[1].inputs == .value(path("title")))
        #expect(pieces[4].inputs == .value(path("x")))
    }

    @Test("Embed slot content keeps its segments and the caller as source")
    func embedSegments() async throws {
        let result = try await report("{% embed 'card', title: entry.title %}{{ entry.y }}{% endembed %}",
                                      partials: ["card": card], context: entry)
        #expect(result.output == "[T|Y]")
        let pieces = try segments(result)
        #expect(pieces.map(\.text) == ["[", "T", "|", "Y", "]"])
        #expect(pieces[1].inputs == .value(path("title")))
        #expect(pieces[3].template == .root)
        #expect(pieces[3].inputs == .value(path("y")))
    }

    @Test("Embed arguments keep their origins with an exact registry")
    func exactRegistryArguments() async throws {
        let template = try LiquidTemplate("{% embed 'card', title: entry.title %}{{ entry.y }}{% endembed %}",
                                          extensionProfile: .layouts)
        let registry = try LiquidTemplateRegistry([.init("card", .parsed(try LiquidTemplate(card, extensionProfile: .layouts)))])
        let options = LiquidReportOptions(composition: .exactRegistry(registry), recordOrigins: LiquidOriginRecording())
        let result = try await LiquidEngine().renderReport(template, context: entry, options: options)
        let pieces = try segments(result)
        #expect(pieces.map(\.text) == ["[", "T", "|", "Y", "]"])
        #expect(pieces[1].inputs == .value(path("title")))
    }

    @Test("block.super keeps the inputs of the replaced content")
    func superSegments() async throws {
        let layout = "{% block title %}{{ entry.title }}{% endblock %}"
        let result = try await report("{% layout 'l' %}{% block title %}{{ entry.x }}/{{ block.super }}{% endblock %}",
                                      partials: ["l": layout], context: entry)
        #expect(result.output == "X/T")
        let pieces = try segments(result)
        #expect(pieces.map(\.text) == ["X", "/", "T"])
        switch pieces[2].inputs {
        case .value(let read): #expect(read == path("title"))
        case .derived(let reads, _): #expect(reads == [path("title")])
        default: Issue.record("block.super lost its input: \(pieces[2].inputs)")
        }
    }

    @Test("The read set of a layout page lists page, layout and partial reads")
    func readSet() async throws {
        let result = try await report("{% layout 'base', section: entry.y %}{% block title %}{{ entry.title }}{% endblock %}{{ entry.x }}",
                                      partials: ["base": base + "{{ section }}"], context: entry, reads: true)
        let reads = try #require(result.reads)
        #expect(Set(reads.values) == [path("title"), path("x"), path("y")])
        #expect(reads.partials == ["base"])
        #expect(reads.layouts == ["base"])
    }
}
