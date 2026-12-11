// SPDX-License-Identifier: Apache-2.0
// Qualification-only controls for the SP02.5 syntax disposition and ownership.
import Foundation

private struct ControlFailure: Error { let message: String }
private func require(_ value: Bool, _ message: String) throws {
    if !value { throw ControlFailure(message: message) }
}
private final class Trace: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func record(_ value: String) { lock.lock(); entries.append(value); lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return entries }
}

@main struct SP025DispositionControls {
    static func main() async throws {
        var rows: [[String: Any]] = []
        let engine = LiquidEngine()
        for (marker, hiddenName) in [("+", "hiddenPlus"), (".", "hiddenDot")] {
            let trace = Trace()
            let hosts = [
                LiquidHostObject(hiddenName, properties: [LiquidHostProperty("v") { trace.record(hiddenName); return "H" }]),
                LiquidHostObject("visible", properties: [LiquidHostProperty("v") { trace.record("visible"); return "V" }])
            ]
            let expression = "{{ \(marker)\(hiddenName).v }}"
            let source = expression + "{{ visible.v }}"
            var framing = try SPParser(source, mode: .lax)
            let document = try framing.frame()
            let outputs = document.frames.filter { $0.kind == "output" && $0.executable }
            try require(outputs.count == 2, "expected separately owned output frames")
            var parser = try SPParser(source, mode: .lax)
            var published = false
            var reason = ""
            var offset = -1
            do {
                let result = try parser.parse()
                published = true
                _ = try await engine.renderWithDiagnostics(result.template, hostObjects: hosts)
                throw ControlFailure(message: "unapproved leading prefix published an AST")
            } catch SPFailure.unsupported(let why, let whereAt) {
                reason = why; offset = whereAt
            }
            try require(!published && trace.snapshot().isEmpty, "rejected prefix gained executable authority")
            rows.append(["kind": "prefix-rejection", "source": source, "sourceBytes": Array(source.utf8),
                         "prefix": marker, "hiddenCapability": hiddenName, "mode": "lax", "outcome": "unsupported",
                         "reason": reason, "offset": offset, "publishedAST": published,
                         "calls": trace.snapshot(), "outputFrames": outputs.map { [$0.span.start.offset, $0.span.end.offset] }])
            var next = try SPParser("{{ visible.v }}", mode: .lax)
            let separatelyParsed = try next.parse()
            let rendered = try await engine.renderWithDiagnostics(separatelyParsed.template, hostObjects: hosts)
            try require(rendered.output == "V" && rendered.diagnostics.isEmpty && trace.snapshot() == ["visible"],
                        "independent subsequent source did not execute exactly once")
            rows.append(["kind": "separately-parsed-positive", "prefix": marker, "output": rendered.output,
                         "calls": trace.snapshot(), "diagnostics": rendered.diagnostics.map(\.message)])

            let protectedTrace = Trace()
            let protectedHosts = [
                LiquidHostObject(hiddenName, properties: [LiquidHostProperty("v") { protectedTrace.record(hiddenName); return "H" }]),
                LiquidHostObject("visible", properties: [LiquidHostProperty("v") { protectedTrace.record("visible"); return "V" }])
            ]
            let protectedSource = "{% comment %}\(expression){% endcomment %}{{ visible.v }}"
            var protectedParser = try SPParser(protectedSource, mode: .lax)
            let protected = try protectedParser.parse()
            let inspection = try engine.inspect(protected.template)
            let value = try await engine.renderWithDiagnostics(protected.template, hostObjects: protectedHosts)
            try require(value.output == "V" && value.diagnostics.isEmpty && protectedTrace.snapshot() == ["visible"],
                        "protected prefix or subsequent output gained incorrect authority")
            try require(inspection.variableRoots == ["visible"], "protected prefix leaked into inspection")
            rows.append(["kind": "protected-followed-by-positive", "prefix": marker, "source": protectedSource,
                         "output": value.output, "calls": protectedTrace.snapshot(), "inspectionRoots": inspection.variableRoots,
                         "diagnostics": value.diagnostics.map(\.message)])
        }
        let witnesses = [
            ("quoted/LaxQuoteRecoveryCases/30/lax", "{{ 'abc' | append:\"x\"\" | z\" | append: \"q\" }}"),
            ("sp021/trailing-dot/lax", "{{ 1. }}"),
            ("sp021/unparenthesized-range/lax", "{{ 1..3 }}")
        ]
        for (id, source) in witnesses {
            var framer = try SPParser(source, mode: .lax)
            let frames = try framer.frame().frames.filter { $0.kind == "output" && $0.executable }
            try require(frames.count == 1, "witness did not have one output frame")
            let frame = frames[0]
            var parser = try SPParser(source, mode: .lax)
            do {
                _ = try parser.parse()
                throw ControlFailure(message: "held witness unexpectedly published an AST")
            } catch LiquidError.syntax(let message, let line, let column) {
                let expectedOffset = id == "quoted/LaxQuoteRecoveryCases/30/lax" ? 21 : 4
                let expectedMessage = expectedOffset == 21 ? "Unexpected quoted token after filter" : "Unexpected numeric suffix"
                try require(line == 1 && column == expectedOffset + 1 && message == expectedMessage,
                            "incorrect terminal syntax diagnostic")
                rows.append(["kind": "remaining-witness", "id": id, "mode": "lax", "sourceBytes": Array(source.utf8),
                             "sourceSpan": [0, source.utf8.count], "frameSpan": [frame.span.start.offset, frame.span.end.offset],
                             "bodySpan": [frame.body.start.offset, frame.body.end.offset], "outcome": "syntax",
                             "reason": message, "line": line ?? -1, "column": column ?? -1,
                             "offset": expectedOffset, "calls": [] as [String], "publishedAST": false])
            }
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]), as: UTF8.self))
    }
}
