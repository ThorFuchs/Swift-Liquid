// SPDX-License-Identifier: Apache-2.0
import Testing
@testable import Liquid

/// Text between tags is framed as one run. Its source index (lines, columns
/// across 256-byte blocks, multi-byte scalars) must still place diagnostics
/// exactly, and the text itself must come through unchanged.
@Suite("Text run framing")
struct TextRunFramingTests {
    private static func text(lines: Int, width: Int, scalar: String) -> String {
        (0..<lines).map { line in String(repeating: scalar, count: width + line % 3) }.joined(separator: "\n")
    }

    @Test func diagnosticsAfterLongTextRunsKeepTheirPosition() throws {
        for scalar in ["a", "ä", "€", "😀"] {
            for (lines, width) in [(1, 0), (1, 255), (1, 256), (1, 257), (3, 120), (9, 70), (40, 13)] {
                let prefix = Self.text(lines: lines, width: width, scalar: scalar) + " { not a tag "
                let source = prefix + "{% if x %}"
                let tail = prefix.split(separator: "\n", omittingEmptySubsequences: false).last!
                do {
                    _ = try LiquidTemplate(source)
                    Issue.record("expected a syntax error for \(scalar) \(lines)x\(width)")
                } catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message, line = liquidError.line, column = liquidError.column;
                    #expect(message == "'if' tag was never closed")
                    #expect(line == lines, "\(scalar) \(lines)x\(width)")
                    #expect(column == tail.unicodeScalars.count + 1, "\(scalar) \(lines)x\(width)")
                }
            }
        }
    }

    @Test func textRunsRenderUnchanged() async throws {
        for scalar in ["a", "€", "%", "}", " { "] {
            let body = Self.text(lines: 5, width: 130, scalar: scalar)
            let source = body + "{{ x }}" + body + "{% if true %}" + body + "{% endif %}" + body
            let output = try await LiquidEngine().render(LiquidTemplate(source), context: ["x": "|"])
            #expect(output == body + "|" + body + body + body)
        }
    }
}
