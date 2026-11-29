// SPDX-License-Identifier: Apache-2.0
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

private struct Input: Decodable {
    let id: String
    let sourceBytes: [UInt8]
    let mode: String
}

private final class Calls: Sendable {
    private let state = NSLock()
    private let host = NSMutableCounter()
    func hit(_ name: String) { state.withLock { host.values[name, default: 0] += 1 } }
    func snapshot() -> [String: Int] { state.withLock { host.values } }
}

private final class NSMutableCounter: @unchecked Sendable {
    // Access is confined to Calls' lock.
    var values: [String: Int] = [:]
}

private struct ProbeFailure: Error {
    let detail: String
}

private func require(_ condition: Bool, _ detail: String) throws {
    guard condition else { throw ProbeFailure(detail: detail) }
}

private func output(_ value: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

private func astShape(_ ast: ASTNode) -> Any {
    func loc(_ location: RenderLocation?) -> Any {
        guard let location else { return NSNull() }
        return ["line": location.line, "suppressErrorText": location.suppressErrorText,
                "original": location.hasOriginalSource] as [String: Any]
    }
    switch ast {
    case .template(let nodes): return ["template", nodes.map(astShape)] as [Any]
    case .liquid(let nodes): return ["liquid", nodes.map(astShape)] as [Any]
    case .text(let value): return ["text", Array(value.string.utf8)] as [Any]
    case .raw(let value): return ["raw", Array(value.string.utf8)] as [Any]
    case .comment: return ["comment"]
    case .output(let expression, let location):
        return ["output", expressionShape(expression), loc(location)] as [Any]
    case .echo(let expression, let location):
        return ["echo", expressionShape(expression), loc(location)] as [Any]
    case .assign(let name, let value, let location):
        return ["assign", Array(name.string.utf8), expressionShape(value), loc(location)] as [Any]
    default: return ["oracle AST family outside slice"]
    }
}

private func expressionShape(_ expression: LiquidExpression) -> Any {
    switch expression {
    case .variable(let name): return ["variable", Array(name.string.utf8)] as [Any]
    case .literal(.string(let value)): return ["string", Array(value.string.utf8)] as [Any]
    case .literal(.boolean(let value)): return ["boolean", value] as [Any]
    case .literal(.null): return ["nil"]
    case .access(let base, let key, let command):
        return ["access", expressionShape(base), expressionShape(key), command] as [Any]
    case .filtered(let base, let filters):
        let calls = filters.map { filter -> [String: Any] in
            ["name": Array(filter.name.string.utf8), "arguments": filter.arguments.map(expressionShape),
             "namedArguments": filter.namedArguments.map { [$0.name, expressionShape($0.value)] as [Any] }]
        }
        return ["pipeline", expressionShape(base), calls] as [Any]
    default: return ["oracle expression family outside slice"]
    }
}

private func observe(_ fixture: Input, variant: String) async throws -> [String: Any] {
    guard let mode = LiquidSyntaxMode(rawValue: fixture.mode) else { throw ProbeFailure(detail: "invalid mode") }
    let source = String(decoding: fixture.sourceBytes, as: UTF8.self)
    try require(Array(source.utf8) == fixture.sourceBytes, "invalid fixture bytes")
    let calls = Calls()
    let host = LiquidHostObject("h", properties: [LiquidHostProperty("v") { calls.hit("host"); return "H" }])
    let filter = LiquidFilter("review_probe") { _, _, _ in calls.hit("filter"); return "F" }
    let resolver = LiquidTemplateNameResolver(select: { name in calls.hit("resolve"); return name }, missing: { _ in "missing" })
    let engine = try LiquidEngine(filters: [filter], strictFilters: true)
    var row: [String: Any] = ["id": fixture.id, "mode": fixture.mode, "phase": "parse"]
    do {
        let template: LiquidTemplate
        if variant == "slice" {
            var parser = try SPParser(source, mode: mode)
            let result = try parser.parse()
            template = result.template
            row["frames"] = result.frames.map { frame -> [String: Any] in
                ["kind": frame.kind, "span": [frame.span.range.lowerBound, frame.span.range.upperBound],
                 "body": [frame.body.range.lowerBound, frame.body.range.upperBound],
                 "parent": frame.parent as Any? ?? NSNull()]
            }
            row["work"] = result.work
        } else {
            template = try LiquidTemplate(source, syntaxMode: mode)
        }
        row["ast"] = astShape(template.ast)
        let inspection = try engine.inspect(template)
        let partial = try LiquidTemplate("P", syntaxMode: mode)
        let dependencies = try engine.inspectDependencies(template, templates: ["p": partial])
        row["inspection"] = ["roots": inspection.variableRoots, "filters": inspection.filterNames,
                             "partials": inspection.literalPartialNames]
        row["dependencies"] = dependencies.edges.count
        row["phase"] = "render"
        let result = try await engine.renderWithDiagnostics(template, context: ["name": "Swift", "unterminated": "FOUND", "a": ["n": "NESTED"], "value": "ok"],
            hostObjects: [host], partialSources: ["p": "P"], resolver: resolver)
        row["outcome"] = "output"
        row["bytes"] = Array(result.output.utf8)
        row["diagnostics"] = result.diagnostics.map { diagnostic -> [String: Any] in
            ["message": diagnostic.message, "line": diagnostic.line as Any? ?? NSNull(),
             "template": diagnostic.templateName as Any? ?? NSNull()]
        }
    } catch SPFailure.unsupported(let reason, let offset) {
        row["outcome"] = "unsupported"
        row["reason"] = reason
        row["offset"] = offset
    } catch LiquidError.syntax(let reason, let line, let column) {
        row["outcome"] = "syntax"
        row["reason"] = reason
        row["line"] = line as Any? ?? NSNull()
        row["column"] = column as Any? ?? NSNull()
    }
    row["calls"] = calls.snapshot()
    return row
}

private final class Gate: @unchecked Sendable {
    // Semaphores coordinate an authored test worker. The worker cannot proceed
    // past the checkpoint until cancellation has been requested.
    let reached = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
}

private func controls() async throws {
    var evidence: [[String: Any]] = []
    let source = "é😀\r\n{% liquid\r\nassign x = 'λ'\r\necho x\r\n%}"
    var parser = try SPParser(source, mode: .strict2)
    let parsed = try parser.parse()
    try require(parsed.source.span(1, 2) == nil, "interior scalar offset accepted")
    let newline = Array("é😀\r\n".utf8).count
    try require(parsed.source.line(at: newline) == 2 && parsed.source.column(at: newline) == 1, "CRLF coordinates")
    try require(parsed.source.column(at: 6) == 3, "scalar columns")
    var other = try SPParser(source, mode: .strict2, name: "same bytes, different registration")
    let otherResult = try other.parse()
    try require(!parsed.frames[0].span.contains(otherResult.frames[0].span), "cross-source ownership")
    let child = parsed.frames.first { $0.kind == "echo" }!
    try require(parsed.source.line(at: child.span.range.lowerBound) == 4, "liquid body line")
    let authorized = "{{ \"}} {% render 'p' %} {{ h.v | review_probe }}\" }}{% raw %}{{ h.v | review_probe }}{% endraw %}{% comment %}{% raw %}{% endcomment %}{% endraw %}{{ h.v | review_probe }}{% endcomment %}{{ h.v | review_probe }}"
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        let fixture = Input(id: "ownership", sourceBytes: Array(authorized.utf8), mode: mode.rawValue)
        let row = try await observe(fixture, variant: "slice")
        try require(row["outcome"] as? String == "output", "authorized control rejected")
        try require(row["calls"] as? [String: Int] == ["host": 1, "filter": 1], "protected callback or missing positive callback")
        try require(row["dependencies"] as? Int == 0, "protected partial acquired dependency")
        let inspection = row["inspection"] as? [String: [String]]
        try require(inspection?["roots"] == ["h"] && inspection?["filters"] == ["review_probe"] &&
                    inspection?["partials"] == [], "protected inspection or missing positive inspection")
        let rejected = Input(id: "crossing", sourceBytes: Array("{{ 'open {{ h.v | review_probe }}".utf8), mode: mode.rawValue)
        let failure = try await observe(rejected, variant: "slice")
        try require(failure["outcome"] as? String == "syntax" &&
                    failure["calls"] as? [String: Int] == [:], "malformed frame crossed boundary")
        evidence += [row, failure]
        for phase in SPPhase.allCases {
            let gate = Gate()
            var input = "{{ '" + String(repeating: "é", count: 4096) + "' }}"
            let workThreshold = phase == .completion ? 1 : 512
            if phase == .markers { input = "{% comment %}{{" + String(repeating: "x", count: 1024) + "}}{% endcomment %}" }
            if phase == .validation { input = String(repeating: "{{ 'x' }}", count: 600) }
            let task = Task.detached { [input] in
                var parser = try SPParser(input, mode: mode) { current, work in
                    if current == phase && work >= workThreshold {
                        gate.reached.signal()
                        gate.resume.wait()
                    }
                }
                return try parser.parse().work
            }
            let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                DispatchQueue.global().async {
                    continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
                }
            }
            if !reached {
                task.cancel()
                gate.resume.signal()
                throw ProbeFailure(detail: "checkpoint unreachable \(phase)")
            }
            task.cancel()
            gate.resume.signal()
            do {
                _ = try await task.value
                throw ProbeFailure(detail: "cancelled parse returned")
            } catch is CancellationError {
                evidence.append(["mode": mode.rawValue, "phase": phase.rawValue, "outcome": "CancellationError"])
            }
        }
    }
    do {
        _ = try SPParser("é", mode: .lax, limits: LiquidLimits(sourceBytes: 1))
        throw ProbeFailure(detail: "source capacity ignored")
    } catch LiquidError.limitExceeded(let limit) {
        try require(limit == "sourceBytes", "changed capacity identity")
    }
    try output(["phaseOrder": SPPhase.allCases.map(\.rawValue), "rows": evidence])
}

private func benchmarkSource(_ kind: String, _ n: Int) throws -> String {
    switch kind {
    case "combining": return "A{% comment %}{{x}}" + String(repeating: "\u{0301}", count: n) + " endcomment {% endcomment %}B"
    case "two-region":
        let marks = String(repeating: "\u{0301}", count: n)
        return "A{% comment %}{{x}}" + marks + " x " + marks + " endcomment {% endcomment %}B"
    case "dense": return "{% comment %}" + String(repeating: "{{}}", count: n) + "{% endcomment %}"
    case "marker-free": return "A{% comment %}{{x " + String(repeating: "é", count: n) + "{% endcomment %}B"
    case "independent": return String(repeating: "A{% comment %}{{x}}{% endcomment %}B", count: n)
    case "ordinary": return String(repeating: "Hello {{ name | upcase }}! ", count: n)
    default: throw ProbeFailure(detail: "unknown benchmark case")
    }
}

private func benchmark(_ args: [String]) throws {
    let variant = args[0], kind = args[1], size = Int(args[2])!
    let source = try benchmarkSource(kind, size)
    let clocked = args.last != "unclocked"
    let start = clocked ? DispatchTime.now().uptimeNanoseconds : 0
    var row: [String: Any] = [:]
    do {
        let template: LiquidTemplate
        if variant == "slice" {
            var parser = try SPParser(source, mode: .lax)
            let result = try parser.parse()
            template = result.template
            row["work"] = result.work
        } else {
            template = try LiquidTemplate(source)
        }
        row["outcome"] = "accepted"
        row["astNodeCount"] = template.ast.children.count
    } catch LiquidError.syntax(let reason, let line, let column) {
        row["outcome"] = "syntax"
        row["reason"] = reason
        row["line"] = line as Any? ?? NSNull()
        row["column"] = column as Any? ?? NSNull()
    }
    if clocked { row["elapsedNanoseconds"] = DispatchTime.now().uptimeNanoseconds - start }
    row["sourceBytes"] = source.utf8.count
    var usage = rusage()
    #if os(Linux)
    let result = getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
    row["maxRSSUnit"] = "KiB"
    #else
    let result = getrusage(RUSAGE_SELF, &usage)
    row["maxRSSUnit"] = "bytes"
    #endif
    try require(result == 0, "getrusage failed")
    row["maxRSS"] = usage.ru_maxrss
    try output(row)
}

@main struct SourceParserProbe {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("SP00 probe failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "controls":
            try await controls()
        case "observe":
            let inputs = try JSONDecoder().decode([Input].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            var rows: [[String: Any]] = []
            for fixture in inputs { rows.append(try await observe(fixture, variant: args[1])) }
            try output(rows)
        case "benchmark":
            try benchmark(Array(args.dropFirst()))
        default:
            throw ProbeFailure(detail: "expected controls, observe or benchmark")
        }
    }
}
