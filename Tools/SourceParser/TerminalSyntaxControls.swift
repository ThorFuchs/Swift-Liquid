// SPDX-License-Identifier: Apache-2.0
// Same-module, qualification-only terminal syntax controls.
import Foundation
private final class TerminalTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func record(_ entry: String) { lock.lock(); entries.append(entry); lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return entries }
}
@main struct TerminalSyntaxControls {
    static func main() async throws {
        let witnesses: [(String, String, Int, String)] = [
            ("extra-quote", "{{ 'abc' | append:\"x\"\" | z\" | append: \"q\" }}", 21, "Unexpected quoted token after filter"),
            ("trailing-dot", "{{ 1. }}", 4, "Unexpected numeric suffix"),
            ("unparenthesized-range", "{{ 1..3 }}", 4, "Unexpected numeric suffix")
        ]
        var rows: [[String: Any]] = []
        var failures = 0
        for (id, source, offset, message) in witnesses {
            for adjacent in [false, true] {
                let text = source + (adjacent ? "{{ visible.v | visible_probe }}" : "")
                let trace = TerminalTrace()
                let hosts = [LiquidHostObject("visible", properties: [LiquidHostProperty("v") { trace.record("visible"); return "V" }])]
                let filter = LiquidFilter("visible_probe") { _, _, _ in trace.record("filter"); return "F" }
                let resolver = LiquidTemplateNameResolver(select: { name in trace.record("resolver"); return name }, missing: { _ in "missing" })
                let engine = try LiquidEngine(filters: [filter])
                var parser = try SPParser(text, mode: .lax)
                var outcome = ""
                var actualMessage = ""
                var actualLine: Int? = nil
                var actualColumn: Int? = nil
                var published = false
                do {
                    let result = try parser.parse()
                    published = true
                    _ = try await engine.renderWithDiagnostics(result.template, hostObjects: hosts,
                                                               partialSources: ["p": "P"], resolver: resolver)
                    outcome = "published"
                } catch LiquidError.syntax(let m, let line, let column) {
                    outcome = "syntax"; actualMessage = m; actualLine = line; actualColumn = column
                } catch SPFailure.unsupported(let why, let whereAt) {
                    outcome = "unsupported"; actualMessage = why; actualColumn = whereAt + 1
                } catch {
                    outcome = "operational-or-other"; actualMessage = String(describing: error)
                }
                let passed = outcome == "syntax" && actualMessage == message && actualLine == 1 && actualColumn == offset + 1 && !published && trace.snapshot().isEmpty
                if !passed { failures += 1 }
                rows.append(["id": id, "adjacent": adjacent, "sourceBytes": Array(text.utf8), "expectedOffset": offset,
                             "expectedMessage": message, "outcome": outcome, "message": actualMessage,
                             "line": actualLine ?? -1, "column": actualColumn ?? -1, "calls": trace.snapshot(),
                             "publishedAST": published, "passed": passed])
            }
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: ["rows": rows, "failures": failures], options: [.sortedKeys]), as: UTF8.self))
        if failures != 0 { exit(1) }
    }
}
