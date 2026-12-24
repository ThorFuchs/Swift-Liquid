// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

/// Records every write so tests can see the pieces.
private actor PieceSink: LiquidOutputSink {
    var pieces: [String] = []
    let failAfter: Int?
    struct Refused: Error {}
    init(failAfter: Int? = nil) { self.failAfter = failAfter }
    func write(_ chunk: Substring) async throws {
        if let failAfter, pieces.count >= failAfter { throw Refused() }
        pieces.append(String(chunk))
    }
}

@Suite("Output sink", .liquidTimeLimit(.minutes(1)))
struct OutputSinkTests {
    @Test func writesTopLevelPiecesInOrder() async throws {
        let template = try LiquidTemplate("<h1>{{ title }}</h1>{% for i in (1..3) %}{{ i }}{% endfor %}!")
        let sink = PieceSink()
        let report = try await LiquidEngine().renderReport(template, context: ["title": "T"], into: sink)
        #expect(await sink.pieces == ["<h1>", "T", "</h1>", "123", "!"])
        #expect(report.output.isEmpty)
        #expect(report.outputByteCount == 14)
        let plain = try await LiquidEngine().renderReport(template, context: ["title": "T"])
        #expect(plain.outputByteCount == plain.output.utf8.count)
    }

    @Test func failureAfterWritingReportsBytesWritten() async throws {
        let template = try LiquidTemplate("abc{{ 1 | divided_by: 0 }}def")
        let sink = PieceSink()
        do {
            _ = try await LiquidEngine().renderReport(template, into: sink)
            Issue.record("expected a failure")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.bytesWritten == 3)
            #expect(await sink.pieces == ["abc"])
        }
        let recovered = PieceSink()
        let report = try await LiquidEngine().renderReport(template, options: .init(policy: .recover), into: recovered)
        let pieces = await recovered.pieces
        #expect(pieces.first == "abc" && pieces.last == "def" && pieces.count == 3)
        #expect(report.outputByteCount == pieces.joined().utf8.count)
        #expect(report.hasErrors)
    }

    @Test func sinkErrorsPropagateUnchanged() async throws {
        let template = try LiquidTemplate("a{{ x }}b")
        let sink = PieceSink(failAfter: 1)
        await #expect(throws: PieceSink.Refused.self) {
            _ = try await LiquidEngine().renderReport(template, context: ["x": "X"], into: sink)
        }
        #expect(await sink.pieces == ["a"])
    }

    @Test func partialsAndOriginsWorkWithASink() async throws {
        let template = try LiquidTemplate("{% render 'card', t: title %}|{{ title }}")
        let sink = LiquidStringSink()
        let report = try await LiquidEngine().renderReport(template, context: ["title": "T"],
            options: .init(composition: .lazySources(["card": "[{{ t }}]"], resolver: nil),
                           recordOrigins: LiquidOriginRecording()), into: sink)
        #expect(await sink.output == "[T]|T")
        let map = try #require(report.origins)
        #expect(map.segments.reduce(0) { $0 + $1.output.count } == 5)
    }

    @Test func contextualFiltersWriteThroughASink() async throws {
        let title = LiquidFilter(contextual: "site_title") { input, _, context in
            .string((input.stringValue ?? "") + ((try await context.value(at: ["site", "title"])).stringValue ?? ""))
        }
        let engine = try LiquidEngine(filters: [title])
        let template = try LiquidTemplate("<title>{{ 'Hi ' | site_title }}</title>")
        let context: LiquidObject = ["site": .object(["title": "Shelf"])]
        let sink = PieceSink()
        let report = try await engine.renderReport(template, context: context,
                                                   options: .init(recordReads: LiquidReadRecording()), into: sink)
        #expect(await sink.pieces == ["<title>", "Hi Shelf", "</title>"])
        #expect(report.reads?.values.contains(LiquidFieldPath("site", .key("title"))) == true)
    }
}
