// SPDX-License-Identifier: Apache-2.0
// Test-only control. Compile with an instrumented source shadow; never link
// this counter into the library or the experimental parser under evaluation.
import Foundation
import Synchronization

enum CommentDispatchCounter {
    static let count = Mutex<Int>(0)
    static func record() { count.withLock { $0 += 1 } }
    static func read() -> Int { count.withLock { $0 } }
}

@main struct CommentDispatchProbe {
    static func main() async throws {
        let marks = String(repeating: "\u{301}", count: 8192)
        let source = "A{% comment %}{{x" + marks + "}}{% endcomment %}B"
        let invocation = try SONativeInvocation(text: source, name: "root", limits: .default)
        let result = try invocation.finish(mode: .strict2)
        let rendered = try await LiquidEngine().renderWithDiagnostics(result.template)
        let count = CommentDispatchCounter.read()
        let output = ["bytes": source.utf8.count, "outerCommentIterations": count,
                      "renderedBytes": Array(rendered.output.utf8), "work": result.work] as [String: Any]
        print(String(decoding: try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys]), as: UTF8.self))
        guard rendered.output == "AB", rendered.diagnostics.isEmpty else {
            FileHandle.standardError.write(Data("rendering changed\n".utf8))
            exit(1)
        }
        // Only a finite witness: no claim about the full parser or Swift's
        // standard-library operations follows from this threshold.
        guard count <= 32 else {
            FileHandle.standardError.write(Data("comment state dispatch exceeded witness threshold\n".utf8))
            exit(1)
        }
    }
}
