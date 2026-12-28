// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Parser cancellation closure")
struct ParserCancellationClosureTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func noncancelledLongQuotesAndWideValidation(mode: LiquidSyntaxMode) async throws {
        let engine = LiquidEngine()
        for quote in ["'", "\""] {
            let content = String(repeating: "a", count: 4096)
            let source = "{{ " + quote + content + quote + " }}"
            let parsed = try LiquidTemplate(source, syntaxMode: mode)
            #expect(try await engine.render(parsed) == content)
        }
        let wide = "{{ x | append: y" + String(repeating: ", y", count: 512) + " }}"
        let parsed = try LiquidTemplate(wide, syntaxMode: mode)
        #expect(try engine.inspect(parsed).variableRoots == ["x", "y"])
        let nested = "{{ x" + String(repeating: "[x]", count: 20) + " }}"
        #expect(try engine.inspect(template: nested, syntaxMode: mode).variableRoots == ["x"])
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func preCancelledSourceOperationsStayTerminal(mode: LiquidSyntaxMode) async {
        for operation in 0..<5 {
            let task = Task { () throws -> Void in
                withUnsafeCurrentTask { $0?.cancel() }
                let engine = LiquidEngine()
                switch operation {
                case 0: _ = try LiquidTemplate("{{ 'ok' }}", syntaxMode: mode)
                case 1: _ = try engine.inspect(template: "{{ 'ok' }}", syntaxMode: mode)
                case 2: _ = try engine.inspectDependencies(template: "{{ 'ok' }}", syntaxMode: mode)
                case 3: _ = try await engine.render(template: "{{ 'ok' }}", syntaxMode: mode)
                default: _ = try await engine.renderWithDiagnostics(template: "{% render 'p' %}", templates: ["p": "{{ 'ok' }}"], syntaxMode: mode)
                }
            }
            do { try await task.value; Issue.record("Cancelled operation \(operation) returned successfully") }
            catch is CancellationError { }
            catch { Issue.record("Cancelled operation \(operation) returned \(error)") }
        }
    }

    @Test func invalidLimitsRetainAdmissionPrecedence() async {
        let task = Task { () throws -> Void in
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try LiquidTemplate("", limits: LiquidLimits(sourceBytes: 0))
        }
        do { try await task.value; Issue.record("Invalid limits were accepted") }
        catch let liquidError as LiquidError where liquidError.code == .invalidValue { }
        catch { Issue.record("Invalid limits were replaced by \(error)") }
    }
}
