// SPDX-License-Identifier: Apache-2.0
// SP-D29: standalone experimental controls, never linked by the package.
import Foundation
import Synchronization
#if os(Linux)
import Glibc
#else
import Darwin
#endif
private struct ControlError: Error { let message: String }
private func require(_ value: Bool, _ why: String) throws { if !value { throw ControlError(message: why) } }
private final class Trace: Sendable {
    private let events = Mutex<[String]>([])
    func hit(_ value: String) { events.withLock { $0.append(value) } }
    func snapshot() -> [String] { events.withLock { $0 } }
}
@main struct SingleEqualsControls {
    static func main() async {
        var rows: [[String: Any]] = []
        func run(_ id: String, _ body: () async throws -> [String: Any]) async {
            do { var row = try await body(); row["id"] = id; row["status"] = "pass"; rows.append(row) }
            catch { rows.append(["id": id, "status": "fail", "error": String(describing: error)]) }
        }
        for form in ["1 = 2", "1=2", "1 =2", "1= 2"] {
            await run("lax/complete/" + form) {
                let source = "{% if \(form) %}yes{% endif %}"
                var parser = try SPParser(source, mode: .lax)
                let result = try parser.parse()
                guard case .template(let nodes) = result.template.ast, nodes.count == 1,
                      case .if(let condition, _, _, _, _) = nodes[0],
                      case .unknownCondition(let left, let name, let right) = condition,
                      case .literal(.integer(1)) = left, name.string == "=",
                      case .literal(.integer(2)) = right else { throw ControlError(message: "wrong AST") }
                let rendered = try await LiquidEngine().renderWithDiagnostics(result.template)
                try require(rendered.diagnostics.count == 1 && rendered.diagnostics[0].message == "Unknown operator =", "wrong error")
                do { _ = try await LiquidEngine().render(result.template); throw ControlError(message: "render did not throw") }
                catch LiquidError.rendering(let message) { try require(message == "Unknown operator =", "wrong thrown error") }
                return ["sourceBytes": Array(source.utf8), "output": rendered.output, "diagnostic": rendered.diagnostics[0].message]
            }
        }
        await run("lax/operand-order") {
            let trace = Trace()
            let hosts = [LiquidHostObject("left", properties: [LiquidHostProperty("v") { trace.hit("left"); return 1 }]), LiquidHostObject("right", properties: [LiquidHostProperty("v") { trace.hit("right"); return 2 }])]
            let source = "{% if left.v = right.v %}bad{% endif %}"
            var parser = try SPParser(source, mode: .lax); let parsed = try parser.parse()
            let result = try await LiquidEngine().renderWithDiagnostics(parsed.template, hostObjects: hosts)
            try require(trace.snapshot() == ["left", "right"], "wrong operand order")
            try require(result.diagnostics.count == 1 && result.diagnostics[0].message == "Unknown operator =", "wrong diagnostic")
            return ["sourceBytes": Array(source.utf8), "trace": trace.snapshot(), "output": result.output]
        }
        await run("lax/short-circuit") {
            let trace = Trace()
            let host = LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return 1 }])
            let source = "{% if false and hidden.v = 1 %}bad{% else %}ok{% endif %}"
            var parser = try SPParser(source, mode: .lax); let parsed = try parser.parse()
            let result = try await LiquidEngine().renderWithDiagnostics(parsed.template, hostObjects: [host])
            try require(trace.snapshot().isEmpty && result.output == "ok" && result.diagnostics.isEmpty, "short-circuit invoked hidden operand")
            return ["sourceBytes": Array(source.utf8), "trace": trace.snapshot(), "output": result.output]
        }
        for form in ["1 =", "1 = and hidden.v", "1 = +hidden.v", "1 = 2 extra hidden.v", "= hidden.v"] {
            await run("lax/reject/" + form) {
                let trace = Trace(); let host = LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return 1 }])
                let source = "{% if \(form) %}bad{% endif %}"; var parser = try SPParser(source, mode: .lax)
                do { let parsed = try parser.parse(); _ = try await LiquidEngine().render(parsed.template, hostObjects: [host]); throw ControlError(message: "invalid condition published AST") }
                catch SPFailure.unsupported { } catch SPFailure.syntax { } catch LiquidError.syntax { }
                try require(trace.snapshot().isEmpty, "rejected suffix invoked hidden host")
                return ["sourceBytes": Array(source.utf8), "trace": trace.snapshot(), "publishedAST": false]
            }
        }
        for mode: LiquidSyntaxMode in [.strict, .strict2] {
            await run("strict/reject/" + mode.rawValue) {
                let source = "{% if 1 = 2 %}bad{% endif %}"; var parser = try SPParser(source, mode: mode)
                do { _ = try parser.parse(); throw ControlError(message: "strict condition published AST") }
                catch SPFailure.unsupported { } catch SPFailure.syntax { } catch LiquidError.syntax { }
                return ["sourceBytes": Array(source.utf8), "publishedAST": false]
            }
        }
        let failures = rows.filter { ($0["status"] as? String) != "pass" }.count
        do { print(String(decoding: try JSONSerialization.data(withJSONObject: ["rows": rows, "failures": failures], options: [.sortedKeys]), as: UTF8.self)) }
        catch { print("could not encode results"); exit(2) }
        if failures > 0 { exit(1) }
    }
}
