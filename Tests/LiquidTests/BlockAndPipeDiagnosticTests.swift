// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Strict2 unclosed blocks and trailing pipes")
struct BlockAndPipeDiagnosticTests {
    @Test func unclosedControlBlocksRetainOriginalOpening() throws {
        let cases = [("one\n{% if true %}hello", "if", 2),
                     ("{% unless false %}hello", "unless", 1),
                     ("{% for x in (1..2) %}hello", "for", 1),
                     ("{% if true %}\n{% for x in (1..2) %}hello", "for", 2)]
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for (source, tag, expectedLine) in cases {
                do { _ = try LiquidTemplate(source, syntaxMode: mode); Issue.record("Expected unclosed block") }
                catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message, line = liquidError.line;
                    #expect(message == "'\(tag)' tag was never closed")
                    #expect(line == expectedLine)
                }
            }
        }
    }
    @Test func pinnedRejectionsRetainSourceAndReason() async throws {
        // Original templates and expectations from the pinned Shopify corpus.
        let cases: [(String, String, Int)] = [
            ("{% comment %}hello", "'comment' tag was never closed", 1),
            ("{% comment %}{% comment %}inner{% endcomment %}", "'comment' tag was never closed", 1),
            ("{% comment %}", "'comment' tag was never closed", 1),
            ("{%- comment -%}hello", "'comment' tag was never closed", 1),
            ("{% doc %}", "'doc' tag was never closed", 1),
            ("{% doc %}some content here", "'doc' tag was never closed", 1),
            ("{% doc %}{% if true %}hello{% endif %}", "'doc' tag was never closed", 1),
            ("{%- doc -%}content", "'doc' tag was never closed", 1),
            ("hello\n\n{% doc %}content", "'doc' tag was never closed", 3),
            ("{% doc %}a{% enddoc %}{% doc %}b", "'doc' tag was never closed", 1),
            ("{% if x and x | %}{% endif %}", "Expected end_of_string but found pipe", 1),
            ("{% if x | %}{% endif %}", "Expected end_of_string but found pipe", 1),
            ("{% include x | %}", "Expected end_of_string but found pipe", 1),
            ("{% raw %}", "'raw' tag was never closed", 1),
            ("{% raw %}some content", "'raw' tag was never closed", 1),
            ("{% raw %}{% if true %}{% endif %}", "'raw' tag was never closed", 1),
            ("{%- raw -%}content", "'raw' tag was never closed", 1),
            ("{% raw %}a{% endraw %}{% raw %}b", "'raw' tag was never closed", 1),
            ("hello\n\n{% raw %}content", "'raw' tag was never closed", 3),
            ("{% raw %}{% raw %}content", "'raw' tag was never closed", 1),
            ("{% render 'snippet' | %}", "Expected end_of_string but found pipe", 1),
            ("{% unless x and x | %}{% endunless %}", "Expected end_of_string but found pipe", 1),
            ("{% unless x | %}{% endunless %}", "Expected end_of_string but found pipe", 1),
            ("{% unless x || y %}{% endunless %}", "Expected end_of_string but found pipe", 1),
        ]
        let engine = LiquidEngine()
        for (source, expected, expectedLine) in cases + [
            ("{% comment %}{% raw %}hello{% endcomment %}", "'raw' tag was never closed", 1),
            ("{% comment %}{% raw %}hello", "'raw' tag was never closed", 1)
        ] {
            for entry in 0..<4 {
                do {
                    switch entry {
                    case 0: _ = try LiquidTemplate(source, syntaxMode: .strict2)
                    case 1: _ = try await engine.render(template: source, syntaxMode: .strict2)
                    case 2: _ = try await engine.renderWithDiagnostics(template: source, syntaxMode: .strict2)
                    default: _ = try engine.inspect(template: source, syntaxMode: .strict2)
                    }
                    Issue.record("Expected rejection: \(source)")
                } catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message, line = liquidError.line, column = liquidError.column;
                    #expect(message.contains(expected), "\(source), entry \(entry): \(message)")
                    #expect(line == expectedLine && column != nil, "\(source), entry \(entry)")
                }
            }
        }
    }

    @Test func validBlocksAndOtherModesStayBounded() async throws {
        let engine = LiquidEngine()
        #expect(try await engine.render(template: "{% raw %}{{ x }}{% endraw %}|{% comment %}hidden{% endcomment %}ok|{% doc %}note{% enddoc %}", syntaxMode: .strict2) == "{{ x }}|ok|")
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            #expect(try await engine.render(template: "{% raw %} Foobar {% invalid {% {% endraw {% endraw %}", syntaxMode: mode) == " Foobar {% invalid {% {% endraw ")
            #expect(try await engine.render(template: "{% raw %}a{% endrawx %}b{% endraw %}", syntaxMode: mode) == "a{% endrawx %}b")
        }
        #expect(try await engine.render(template: "{% if true %}yes{% endif %}", syntaxMode: .strict2) == "yes")
        let liquidErrors = [
            ("{% liquid\nendfor\n%}", "'endfor' is not a valid delimiter for liquid tags. use %}"),
            ("{% liquid\nassign\n%}", "Syntax Error in 'assign' - Valid syntax: assign [var] = [source]"),
            ("{% liquid\nassign x = 1\nassign\n%}", "Syntax Error in 'assign' - Valid syntax: assign [var] = [source]"),
            ("{% liquid\nfor i in (1..3)\necho i\n%}", "'for' tag was never closed")
        ]
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            for (source, expected) in liquidErrors {
                do { _ = try LiquidTemplate(source, syntaxMode: mode); Issue.record("Expected liquid-body rejection") }
                catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message, line = liquidError.line, column = liquidError.column;
                    #expect(message == expected)
                    #expect(line == nil && column == nil)
                }
            }
            #expect(try await engine.render(template: "{% liquid\nfor i in (1..2)\necho i\nendfor\n%}", syntaxMode: mode) == "12")
        }
        for mode in [LiquidSyntaxMode.lax, .strict] {
            do { _ = try LiquidTemplate("{% raw %}text", syntaxMode: mode); Issue.record("Expected rejection") }
            catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message; #expect(message == "Unexpected token: text()") }
            do { _ = try LiquidTemplate("{% doc %}text", syntaxMode: mode); Issue.record("Expected rejection") }
            catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message; #expect(message == "Unclosed delimiter 'doc'") }
        }
        // Ruby accepts markup on the closing doc tag, while an incomplete
        // nested doc boundary still receives its established rejection.
        #expect(try await engine.render(template: "{% doc %}123{% enddoc xyz %}ok", syntaxMode: .strict2) == "ok")
        do { _ = try LiquidTemplate("{% doc %}{% doc %}content", syntaxMode: .strict2); Issue.record("Expected rejection") }
        catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message;
            #expect(message == "Syntax Error in 'doc' - Nested doc tags are not allowed")
        }
        let worker = Task { () async throws -> String in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.render(template: "{% raw %}text", syntaxMode: .strict2)
        }
        await #expect(throws: CancellationError.self) { try await worker.value }
    }
}
