// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private actor Pieces: LiquidOutputSink {
    var pieces: [String] = []
    func write(_ chunk: Substring) async throws { pieces.append(String(chunk)) }
}

private let shout = LiquidTag.block("shout") { call in try await call.renderBody().uppercased() }
private let greet = LiquidTag.inline("greet", markup: .arguments) { call in "Hello, \(try call.arguments.string(0))" }
private let siteName = LiquidTag.inline("site_name") { call in
    (try await call.context.value(at: ["site", "name"])).stringValue ?? ""
}

private func tagProfile() throws -> LiquidExtensionProfile {
    try LiquidExtensionProfile(name: "test.report-tags", tags: [shout, greet, siteName])
}

private let context: LiquidObject = [
    "site": .object(["name": "Shelf"]),
    "page": .object(["title": "Home", "author": "Ada"]),
]

@Suite("Report rendering with application profiles", .liquidTimeLimit(.minutes(1)))
struct ReportProfileTests {
    @Test func applicationTagsRenderThroughTheReportRoute() async throws {
        let profile = try tagProfile()
        let template = try LiquidTemplate("{% shout %}{{ page.title }}{% endshout %} {% greet page.author %}", extensionProfile: profile)
        let report = try await LiquidEngine().renderReport(template, context: context)
        #expect(report.output == "HOME Hello, Ada")
        let plain = try await LiquidEngine().render(template, context: context)
        #expect(report.output == plain)
    }

    @Test func sinksReadSetsAndOriginsSeeApplicationTags() async throws {
        let profile = try tagProfile()
        let template = try LiquidTemplate("<p>{% greet page.author %}</p>{% shout %}{{ page.title }}{% endshout %}{% site_name %}",
                                          extensionProfile: profile)
        let sink = Pieces()
        let report = try await LiquidEngine().renderReport(template, context: context,
            options: .init(recordOrigins: LiquidOriginRecording(), recordReads: LiquidReadRecording()), into: sink)
        #expect(await sink.pieces == ["<p>", "Hello, Ada", "</p>", "HOME", "Shelf"])
        let reads = try #require(report.reads)
        #expect(reads.values == [LiquidFieldPath("page", .key("author")), LiquidFieldPath("page", .key("title")),
                                 LiquidFieldPath("site", .key("name"))])
        let origins = try #require(report.origins)
        #expect(origins.segments.first?.output == 0..<3)
        #expect(origins.segments.last?.output.upperBound == report.outputByteCount)
        #expect(report.outputByteCount == "<p>Hello, Ada</p>HOMEShelf".utf8.count)
    }

    @Test func partialsWithAnotherFilterProfileAreRejected() async throws {
        let profile = try tagProfile()
        let filters = try LiquidExtensionProfile(name: "test.report-filters",
                                                 filters: [LiquidFilter("twice") { value, _, _ in value }])
        let root = try LiquidTemplate("{% greet 'x' %}", extensionProfile: profile)
        let partial = try LiquidTemplate("{{ 1 | twice }}", extensionProfile: filters)
        do {
            _ = try await LiquidEngine().renderReport(root, options: .init(composition: .parsed(["p": partial])))
            Issue.record("Expected the partial's filter profile to be rejected")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
    }
}
