// Test-only instrumentation, compiled exclusively with a disposable shadow.
import Foundation
import Dispatch

final class ParserAuditProbe: @unchecked Sendable {
    static let shared = ParserAuditProbe()
    private let lock = NSLock()
    private var counters: [String: Int] = [:]
    private var gateLabel: String?
    private var gateAt = 0
    private var gateHits = 0
    private var entered = DispatchSemaphore(value: 0)
    private var proceed = DispatchSemaphore(value: 0)

    func reset() {
        lock.lock(); counters = [:]; gateLabel = nil; gateAt = 0; gateHits = 0
        entered = DispatchSemaphore(value: 0); proceed = DispatchSemaphore(value: 0); lock.unlock()
    }
    func arm(_ label: String, at: Int) {
        reset(); lock.lock(); gateLabel = label; gateAt = at; lock.unlock()
    }
    func hit(_ label: String, weight: Int = 1) {
        lock.lock()
        counters[label, default: 0] += weight
        var pause = false
        if gateLabel == label {
            gateHits += 1
            if gateHits == gateAt { gateLabel = nil; pause = true }
        }
        let enterSignal = entered, continueSignal = proceed
        lock.unlock()
        if pause { enterSignal.signal(); continueSignal.wait() }
    }
    func waitForGate() -> Bool { entered.wait(timeout: .now() + 20) == .success }
    func releaseGate() { proceed.signal() }
    func snapshot() -> [String: Int] { lock.lock(); defer { lock.unlock() }; return counters }
}

enum AuditOutcome: String, Sendable { case success, cancellation, syntax, limit, recovered, other }
func outcome(_ source: String, mode: LiquidSyntaxMode, capacity: Int) -> AuditOutcome {
    do { _ = try LiquidTemplate(source, syntaxMode: mode, limits: LiquidLimits(sourceBytes: capacity)); return .success }
    catch is CancellationError { return .cancellation }
    catch LiquidError.syntax { return .syntax }
    catch LiquidError.limitExceeded { return .limit }
    catch { return .other }
}
func sample(_ label: String, size: Int, _ source: String, mode: LiquidSyntaxMode, capacity: Int) -> [String: Any] {
    ParserAuditProbe.shared.reset()
    let result = outcome(source, mode: mode, capacity: capacity)
    return ["fixture": label, "size": size, "mode": mode.rawValue, "sourceBytes": source.utf8.count,
            "capacity": capacity, "outcome": result.rawValue, "counters": ParserAuditProbe.shared.snapshot()]
}
func source(_ name: String, _ n: Int) -> String {
    switch name {
    case "literal": return "{{ '" + String(repeating: "a", count: n) + "' }}"
    case "unterminated": return "{{ '" + String(repeating: "a", count: n) + " }}"
    case "whitespace": return "{{ " + String(repeating: " ", count: n) + "x }}"
    case "identifier": return "{{ " + String(repeating: "a", count: n) + " }}"
    case "raw": return "{% raw %}" + String(repeating: "a", count: n) + "{% endraw %}"
    case "comment": return "{% comment %}" + String(repeating: "{{}}", count: n) + "{% endcomment %}"
    case "filters": return "{{ x" + String(repeating: " | append: 'a'", count: n / 8) + " }}"
    case "nested": return "{{ x" + String(repeating: "[x]", count: n / 16) + " }}"
    case "delimiters": return String(repeating: "{{x}}", count: n)
    case "diagnostic": return "{{ (1" + String(repeating: " ", count: n) + ", 5) }}"
    default: fatalError("unknown fixture")
    }
}
func json(_ value: Any) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}
func work() -> Bool {
    let modes: [LiquidSyntaxMode] = [.lax, .strict, .strict2]
    let names = ["literal", "unterminated", "whitespace", "identifier", "raw", "comment", "filters", "nested", "delimiters", "diagnostic"]
    var rows: [[String: Any]] = [], failures: [String] = []
    for mode in modes {
        for n in [128, 256, 512, 1024] {
            for name in names {
                let input = source(name, n), count = input.utf8.count
                for capacity in [count - 1, count, count + 4096] {
                    let row = sample(name, size: n, input, mode: mode, capacity: capacity)
                    rows.append(row)
                    if capacity < count {
                        if row["outcome"] as! String != "limit" || !(row["counters"] as! [String: Int]).isEmpty { failures.append("source admission \(mode.rawValue) \(name)") }
                        continue
                    }
                    if name == "diagnostic" && mode == .strict2 {
                        let counters = row["counters"] as! [String: Int]
                        if counters["diagnostic_reconstruction"] != 1 || row["outcome"] as! String != "syntax" { failures.append("diagnostic reconstruction n=\(n)") }
                    }
                    if name == "comment" {
                        let counters = row["counters"] as! [String: Int]
                        let expected = 2 * n * (n + 1) + 16 * n
                        if counters["comment_suffix_bytes"] != expected || row["outcome"] as! String != "success" {
                            failures.append("comment \(mode.rawValue) n=\(n) observed=\(String(describing: counters["comment_suffix_bytes"])) expected=\(expected)")
                        }
                    }
                }
            }
        }
    }
    var budgets: [[String: Any]] = []
    let witness = source("comment", 512)
    for mode in modes {
        var snapshots: [[String: Int]] = []
        for steps in [1, 1_000_000] {
            ParserAuditProbe.shared.reset()
            let result: AuditOutcome
            do { _ = try LiquidTemplate(witness, syntaxMode: mode, limits: LiquidLimits(sourceBytes: witness.utf8.count, renderSteps: steps)); result = .success }
            catch is CancellationError { result = .cancellation }
            catch LiquidError.syntax { result = .syntax }
            catch LiquidError.limitExceeded { result = .limit }
            catch { result = .other }
            let counters = ParserAuditProbe.shared.snapshot(); snapshots.append(counters)
            budgets.append(["mode":mode.rawValue, "renderSteps":steps, "outcome":result.rawValue, "counters":counters])
            if result != .success { failures.append("render-step parse budget \(mode.rawValue) \(steps)") }
        }
        if snapshots[0] != snapshots[1] { failures.append("render-step counters differ \(mode.rawValue)") }
    }
    json(["kind":"work", "rows":rows, "renderBudgetChecks":budgets, "failures":failures])
    return failures.isEmpty
}
func synchronized(_ label: String, at: Int, source: String, mode: LiquidSyntaxMode) async -> [String: Any] {
    let probe = ParserAuditProbe.shared; probe.arm(label, at: at)
    let task = Task.detached { outcome(source, mode: mode, capacity: source.utf8.count + 16) }
    let reached = probe.waitForGate()
    if reached { task.cancel() }
    probe.releaseGate()
    let result = await task.value
    return ["phase":label,"mode":mode.rawValue,"sourceBytes":source.utf8.count,"gateReached":reached,"outcome":result.rawValue,"counters":probe.snapshot()]
}
func publicOutcome(_ operation: String, source: String, mode: LiquidSyntaxMode) async -> AuditOutcome {
    do {
        let engine = LiquidEngine()
        switch operation {
        case "inspect_root": _ = try engine.inspect(template: source, syntaxMode: mode)
        case "dependency_root": _ = try engine.inspectDependencies(template: source, syntaxMode: mode)
        case "dependency_partial": _ = try engine.inspectDependencies(template: "root", templates: ["p": source], syntaxMode: mode)
        case "render_partial": _ = try await engine.render(template: "{% render 'p' %}", templates: ["p":source], syntaxMode: mode)
        case "recovering_partial":
            let result = try await engine.renderWithDiagnostics(template: "{% render 'p' %}", templates: ["p":source], syntaxMode: mode)
            return result.diagnostics.isEmpty ? .success : .recovered
        default: return .other
        }
        return .success
    } catch is CancellationError { return .cancellation }
      catch LiquidError.syntax { return .syntax }
      catch LiquidError.limitExceeded { return .limit }
      catch { return .other }
}
func synchronizedPublic(_ operation: String, mode: LiquidSyntaxMode) async -> [String: Any] {
    let source = "{{ '}}" + String(repeating:"a",count:4096)
    let probe = ParserAuditProbe.shared; probe.arm("quoted_scan", at: 256)
    let task = Task.detached { await publicOutcome(operation, source: source, mode: mode) }
    let reached = probe.waitForGate()
    if reached { task.cancel() }; probe.releaseGate()
    let result = await task.value
    return ["phase":"public_" + operation,"mode":mode.rawValue,"sourceBytes":source.utf8.count,"gateReached":reached,"outcome":result.rawValue,"counters":probe.snapshot()]
}
func block(_ semaphore: DispatchSemaphore) { semaphore.wait() }
func blockUntil(_ semaphore: DispatchSemaphore) -> Bool { semaphore.wait(timeout: .now() + 20) == .success }
func cancellation() async -> Bool {
    var rows: [[String: Any]] = []
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        let started = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
        let before = Task.detached { () -> AuditOutcome in
            started.signal(); block(go)
            return outcome("{{ 'ok' }}", mode: mode, capacity: 100)
        }
        let reached = blockUntil(started)
        if reached { before.cancel() }; go.signal()
        rows.append(["phase":"before_admission", "mode":mode.rawValue, "gateReached":reached, "outcome":await before.value.rawValue])
        rows.append(await synchronized("quoted_scan", at: 256, source: "{{ '}}" + String(repeating:"a",count:4096), mode:mode))
        rows.append(await synchronized("quoted_scan", at: 256, source: "{{ '" + String(repeating:"a",count:4096) + "' }}", mode:mode))
        rows.append(await synchronized("whitespace_inner", at: 256, source: "{{ " + String(repeating:" ",count:4096) + "x }}", mode:mode))
        rows.append(await synchronized("raw_scan", at: 256, source: "{% raw %}" + String(repeating:"a",count:4096) + "{% endraw %}", mode:mode))
        rows.append(await synchronized("comment_suffix_bytes", at: 40, source: "{% comment %}" + String(repeating:"{{}}",count:128) + "{% endcomment %}", mode:mode))
        rows.append(await synchronized("parser_advance", at: 100, source: "{{ x | append: y" + String(repeating:", y",count:512) + " }}", mode:mode))
        rows.append(await synchronized("validation_expression", at: 100, source: "{{ x | append: y" + String(repeating:", y",count:512) + " }}", mode:mode))
        rows.append(await synchronized("before_template_return", at: 1, source: "hello", mode:mode))
        if mode == .strict2 { rows.append(await synchronized("diagnostic_reconstruction", at: 1, source: "{{ (1, 5) }}", mode:mode)) }
        for operation in ["inspect_root", "dependency_root", "dependency_partial", "render_partial", "recovering_partial"] { rows.append(await synchronizedPublic(operation, mode:mode)) }
    }
    let failures = rows.filter { ($0["gateReached"] as? Bool) != true || ($0["outcome"] as? String) != AuditOutcome.cancellation.rawValue }
    json(["kind":"cancellation", "expected":"cancellation", "rows":rows, "failureCount":failures.count])
    return failures.isEmpty
}
@main struct Main {
    static func main() async {
        let result: Bool
        switch CommandLine.arguments.dropFirst().first {
        case "work": result = work()
        case "cancellation": result = await cancellation()
        default: print("usage: probe work|cancellation"); exit(2)
        }
        if !result { exit(1) }
    }
}
