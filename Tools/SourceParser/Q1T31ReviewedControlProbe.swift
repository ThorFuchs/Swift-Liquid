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
    func hit(_ name: String) {
        state.withLock {
            host.values[name, default: 0] += 1
            host.trace.append(name)
        }
    }
    func trace() -> [String] { state.withLock { host.trace } }
    func snapshot() -> [String: Int] { state.withLock { host.values } }
}

private final class NSMutableCounter: @unchecked Sendable {
    // Access is confined to Calls' lock.
    var values: [String: Int] = [:]
    var trace: [String] = []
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

private func astShape(_ ast: ASTNode, primaries: Bool) -> Any {
    func loc(_ location: RenderLocation?) -> Any {
        guard let location else { return NSNull() }
        return ["line": location.line, "suppressErrorText": location.suppressErrorText,
                "original": location.hasOriginalSource] as [String: Any]
    }
    switch ast {
    case .template(let nodes): return ["template", nodes.map { astShape($0, primaries: primaries) }] as [Any]
    case .liquid(let nodes): return ["liquid", nodes.map { astShape($0, primaries: primaries) }] as [Any]
    case .text(let value): return ["text", Array(value.string.utf8)] as [Any]
    case .raw(let value): return ["raw", Array(value.string.utf8)] as [Any]
    case .comment: return ["comment"]
    case .output(let expression, let location):
        return ["output", expressionShape(expression, primaries: primaries), loc(location)] as [Any]
    case .echo(let expression, let location):
        return ["echo", expressionShape(expression, primaries: primaries), loc(location)] as [Any]
    case .assign(let name, let value, let location):
        return ["assign", Array(name.string.utf8), expressionShape(value, primaries: primaries), loc(location)] as [Any]
    case .if(let condition, let body, let branches, let fallback, let location):
        return ["if", conditionExpressionShape(condition), body.map { astShape($0, primaries: primaries) },
                branches.map { [conditionExpressionShape($0.0), $0.1.map { astShape($0, primaries: primaries) }] as [Any] },
                fallback.map { $0.map { astShape($0, primaries: primaries) } } as Any? ?? NSNull(), loc(location)] as [Any]
    case .unless(let condition, let body, let fallback, let location):
        return ["unless", conditionExpressionShape(condition), body.map { astShape($0, primaries: primaries) },
                fallback.map { $0.map { astShape($0, primaries: primaries) } } as Any? ?? NSNull(), loc(location)] as [Any]
    default: return ["oracle AST family outside slice"]
    }
}

private enum ProbeProfile {
    case standard, numeric, grammar, condition
}

private func argumentValue(_ value: LiquidValue) throws -> String {
    switch value {
    case .string(let text): return text
    case .integer(let integer): return String(integer)
    case .number(let number): return String(number)
    case .bool(let value): return String(value)
    case .null: return "nil"
    case .array(let values): return "[" + (try values.map(argumentValue)).joined(separator: ",") + "]"
    case .object: throw ProbeFailure(detail: "unexpected object in argument probe")
    }
}

private func expressionShape(_ expression: LiquidExpression, primaries: Bool) -> Any {
    switch expression {
    case .variable(let name): return ["variable", Array(name.string.utf8)] as [Any]
    case .literal(.string(let value)): return ["string", Array(value.string.utf8)] as [Any]
    case .literal(.boolean(let value)): return ["boolean", value] as [Any]
    case .literal(.null): return ["nil"]
    case .literal(.integer(let value)) where primaries: return ["integer", String(value)]
    case .literal(.number(let value, let float)) where primaries: return ["number", String(value), float] as [Any]
    case .literal(.special(let value)) where primaries: return ["special", String(describing: value)]
    case .access(let base, let key, let command):
        return ["access", expressionShape(base, primaries: primaries), expressionShape(key, primaries: primaries), command] as [Any]
    case .range(let start, let end) where primaries:
        return ["range", expressionShape(start, primaries: primaries), expressionShape(end, primaries: primaries)] as [Any]
    case .filtered(let base, let filters):
        let calls = filters.map { filter -> [String: Any] in
            ["name": Array(filter.name.string.utf8), "arguments": filter.arguments.map { expressionShape($0, primaries: primaries) },
             "namedArguments": filter.namedArguments.map { [$0.name, expressionShape($0.value, primaries: primaries)] as [Any] }]
        }
        return ["pipeline", expressionShape(base, primaries: primaries), calls] as [Any]
    default: return ["oracle expression family outside slice"]
    }
}

private func conditionExpressionShape(_ expression: LiquidExpression) -> Any {
    if case .binary(let left, let op, let right) = expression {
        return ["binary", String(describing: op), conditionExpressionShape(left), conditionExpressionShape(right)] as [Any]
    }
    if case .unknownCondition(let left, let name, let right) = expression {
        return ["unknownCondition", Array(name.string.utf8), conditionExpressionShape(left), conditionExpressionShape(right)] as [Any]
    }
    if case .unary(let op, let child) = expression {
        return ["unary", String(describing: op), conditionExpressionShape(child)] as [Any]
    }
    return expressionShape(expression, primaries: true)
}

private func conditionASTShape(_ ast: ASTNode) -> Any {
    guard case .template(let nodes) = ast, nodes.count == 1,
          case .if(let expression, _, _, _, _) = nodes[0] else {
        return ["unexpected condition harness AST"]
    }
    return ["if", conditionExpressionShape(expression)] as [Any]
}

private func observe(_ fixture: Input, variant: String, primaryBindings: Bool = false, lookupBindings: Bool = false, profile: ProbeProfile = .standard, contextJSON: String? = nil, representative: Bool = false) async throws -> [String: Any] {
    try require(variant == "oracle" || variant == "combined" || variant == "native", "unknown SP01.1 observation variant")
    guard let mode = LiquidSyntaxMode(rawValue: fixture.mode) else { throw ProbeFailure(detail: "invalid mode") }
    let source = String(decoding: fixture.sourceBytes, as: UTF8.self)
    try require(Array(source.utf8) == fixture.sourceBytes, "invalid fixture bytes")
    let calls = Calls()
    let host = LiquidHostObject("h", properties: [LiquidHostProperty("v") { calls.hit("host"); return "H" }])
    let filter = LiquidFilter("review_probe") { _, _, _ in calls.hit("filter"); return "F" }
    let resolver = LiquidTemplateNameResolver(select: { name in calls.hit("resolve"); return name }, missing: { _ in "missing" })
    let hidden = LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { calls.hit("protectedHost"); return "X" }])
    let visible = LiquidHostObject("visible", properties: [LiquidHostProperty("v") { calls.hit("independentHost"); return "V" }])
    let hiddenFilter = LiquidFilter("hidden_probe") { _, _, _ in calls.hit("protectedFilter"); return "X" }
    let visibleFilter = LiquidFilter("visible_probe") { _, _, _ in calls.hit("independentFilter"); return "V" }
    var filters = [filter, hiddenFilter, visibleFilter]
    if profile == .grammar {
        filters.append(LiquidFilter("grammar_probe") { value, positional, named in
            calls.hit("grammar-probe")
            let pos = try positional.map(argumentValue).joined(separator: ",")
            let names = try named.entries.map { try $0.key + "=" + argumentValue($0.value) }.joined(separator: ",")
            return .string(try argumentValue(value) + ";pos[" + pos + "];named[" + names + "]")
        })
    }
    let engine = try LiquidEngine(filters: filters, strictFilters: true)
    var row: [String: Any] = ["id": fixture.id, "mode": fixture.mode, "phase": "parse"]
    do {
        let template: LiquidTemplate
        if variant == "native" {
            let invocation = try SONativeInvocation(text: source, name: "root", limits: .default)
            let result = try invocation.finish(mode: mode)
            template = result.template
            row["frames"] = try (0..<result.tape.frameCount).map { index -> [String: Any] in
                let event = try result.tape.event(at: index)
                return ["role": String(describing: event.role), "protection": String(describing: event.protection),
                        "span": [event.complete.lowerBound, event.complete.upperBound],
                        "body": [event.body.lowerBound, event.body.upperBound],
                        "payload": event.payload.map { [$0.lowerBound, $0.upperBound] } as Any? ?? NSNull(),
                        "parent": event.parent as Any? ?? NSNull()]
            }
            row["work"] = result.work
        } else if variant == "combined" {
            var parser = try SPParser(source, mode: mode)
            let result: SPResult
            do { result = try profile == .condition ? parser.conditionHarness() : parser.parse() }
            catch {
                row["work"] = parser.observedWork
                throw error
            }
            template = result.template
            row["frames"] = frameRecords(result.frames)
            row["work"] = result.work
            if !result.recoveries.isEmpty {
                row["recoveries"] = result.recoveries.map { recovery in
                    ["diagnostic": recovery.diagnostic,
                     "span": [recovery.span.start.offset, recovery.span.end.offset],
                     "sourceBytes": Array(result.source.bytes[recovery.span.range]),
                     "line": result.source.line(at: recovery.span.start.offset),
                     "column": result.source.column(at: recovery.span.start.offset)] as [String: Any]
                }
            }
        } else {
            let oracleSource = profile == .condition && !representative ? source + "T{% else %}F{% endif %}" : source
            template = try LiquidTemplate(oracleSource, syntaxMode: mode)
        }
        row["ast"] = profile == .condition && variant == "combined"
            ? conditionASTShape(template.ast) : astShape(template.ast, primaries: primaryBindings)
        let inspection = try engine.inspect(template)
        let partial = try LiquidTemplate("P", syntaxMode: mode)
        let dependencies = try engine.inspectDependencies(template, templates: ["p": partial])
        row["inspection"] = ["roots": inspection.variableRoots, "filters": inspection.filterNames,
                             "partials": inspection.literalPartialNames]
        row["dependencies"] = dependencies.edges.count
        row["phase"] = "render"
        var context: LiquidObject = ["name": "Swift", "unterminated": "FOUND", "a": ["n": "NESTED"],
                                     "value": "ok", "one": 1, "zero": 0, "λ": ["κ": "Unicode"]]
        if primaryBindings {
            context = ["obj": ["color": "red", "child": ["seq": [["leaf": "nested"]]],
                                "é": "composed", "é": "decomposed", "a.b": "literal dot",
                                "": "empty key", "size": "stored size", "}} {{ h.v }}": "protected key"],
                       "seq": ["first", "last"], "key": "color", "selectors": ["index": "color"],
                       "slot": "index", "true": ["color": "red"], "some-thing": "dash",
                       "predicate?": "predicate", "λ": ["κ": "Unicode"], "literal.name": "self slot",
                       "123abc": "digit-root", "1e3": "exponent-root", "a-1": "dash-digit", "a--b": "double-dash"]
        }
        var hosts = [host, hidden, visible]
        if lookupBindings || profile == .numeric {
            context = ["": "scope", "key": "", "obj": ["": "stored", "other": "wrong"],
                       "tree": ["": ["": ["leaf": "nested"], "leaf": "green"], "leaf": "wrong"],
                       "holder": ["child": ["": "terminal", "other": "wrong"]],
                       "missing": ["other": "wrong"], "nullValue": ["": nil], "falseValue": ["": false],
                       "array": ["x", "y"], "text": "str", "number": 5, "boolean": false,
                       "exact": ["a.b": "dot", "é": "composed", "é": "decomposed", "01": "leading"], "numeric": "01"]
            hosts.append(LiquidHostObject("indexed", indexer: LiquidHostIndexer { key in
                calls.hit(key == .string("") ? "indexed.empty" : "unexpected")
                return key == .string("") ? "index" : nil
            }))
            hosts.append(LiquidHostObject("failure", indexer: LiquidHostIndexer { key in
                calls.hit(key == .string("") ? "failure.empty" : "unexpected")
                throw LiquidHostFailure("empty key failed")
            }))
            hosts.append(LiquidHostObject("boxed", stringValue: "box"))
        }
        if profile == .numeric {
            let extra: LiquidObject = ["01": "root-lead",
                "numbers": ["0": "z", "1": "o", "01": "lead", "001": "double", "+1": "plus", "-1": "minus",
                            "-0": "neg-zero", "9223372036854775807": "max", "-9223372036854775808": "min",
                            "9223372036854775808": "above", "-9223372036854775809": "below"],
                "numericTree": ["01": ["-0": "nested"]]]
            context = LiquidObject(context.entries + extra.entries)
            hosts.append(LiquidHostObject("numericHost", indexer: LiquidHostIndexer { key in
                switch key {
                case .string("01"): calls.hit("string-01"); return "literal"
                case .integer(1): calls.hit("integer-1"); return "index"
                default: calls.hit("unexpected"); return nil
                }
            }))
        }
        if profile == .grammar || profile == .condition {
            let extra: LiquidObject = ["lower": -2, "upper": 4, "textLo": "2", "textHi": "4", "fraction": 2.5,
                "bounds": ["lo": 2, "hi": 4], "left": "lo", "right": "hi",
                "selectors": ["left": "lo", "right": "hi"]]
            context = LiquidObject(context.entries + extra.entries)
            for (name, value) in [("gh1", "A"), ("gh2", "B"), ("gh3", "C"), ("gh4", "D")] {
                hosts.append(LiquidHostObject(name, properties: [LiquidHostProperty("v") {
                    calls.hit(name)
                    return .string(value)
                }]))
            }
        }
        if profile == .condition {
            hosts.append(LiquidHostObject("boom", properties: [LiquidHostProperty("v") {
                calls.hit("boom")
                throw LiquidHostFailure("condition host failure")
            }]))
        }
        if let contextJSON {
            try require(contextJSON.utf8.count <= 4096, "pinned primitive profile exceeds context bound")
            guard case .object(let exact) = try LiquidValue(json: contextJSON) else {
                throw ProbeFailure(detail: "pinned primitive context must be an object")
            }
            context = exact
            hosts.removeAll()
        }
        let result = try await engine.renderWithDiagnostics(template, context: context,
            hostObjects: hosts, partialSources: ["p": "P"], resolver: resolver)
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
    row["trace"] = calls.trace()
    return row
}

private func frameRecords(_ frames: [SPOwnedFrame]) -> [[String: Any]] {
    frames.map { frame in
        ["kind": frame.kind, "span": [frame.span.start.offset, frame.span.end.offset],
         "body": [frame.body.start.offset, frame.body.end.offset],
         "parent": frame.parent as Any? ?? NSNull(), "executable": frame.executable]
    }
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
    try require(parsed.source.span(-1, 0) == nil && parsed.source.span(3, 0) == nil &&
                parsed.source.span(0, parsed.source.bytes.count + 1) == nil, "invalid span admitted")
    let sourceWithLongLine = String(repeating: "😀", count: 1025) + "\rλ"
    var long = try SPParser(sourceWithLongLine, mode: .lax)
    let coordinates = try long.parse().source
    try require(coordinates.column(at: coordinates.bytes.count) == 1028 &&
                coordinates.line(at: coordinates.bytes.count) == 1, "bounded long-line scalar prefix")
    var cursor = try parsed.source.cursor(in: parsed.source.span(0, 2)!)
    try cursor.advance(to: 2)
    try require(cursor.current == nil, "cursor escaped")
    do { try cursor.advance(); throw ProbeFailure(detail: "advanced beyond span") }
    catch SPFailure.invalidOwnership {}
    evidence.append(["outcome": "coordinates and invalid spans checked"])
    var other = try SPParser(source, mode: .strict2, name: "root")
    let otherResult = try other.parse()
    try require(!parsed.frames[0].span.contains(otherResult.frames[0].span), "cross-source ownership")
    do {
        _ = try parsed.source.cursor(in: otherResult.frames[0].span)
        throw ProbeFailure(detail: "cross-source cursor admitted")
    } catch SPFailure.invalidOwnership {}
    let child = parsed.frames.first { $0.kind == "echo" }!
    try require(parsed.source.line(at: child.span.range.lowerBound) == 4, "liquid body line")
    let authorized = "{{ \"}} {% render 'p' %} {{ h.v | review_probe }}\" }}{% raw %}{{ h.v | review_probe }}{% endraw %}{% comment %}{% raw %}{% endcomment %}{% endraw %}{{ h.v | review_probe }}{% endcomment %}{{ h.v | review_probe }}"
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        let fixture = Input(id: "ownership", sourceBytes: Array(authorized.utf8), mode: mode.rawValue)
        let row = try await observe(fixture, variant: "combined")
        try require(row["outcome"] as? String == "output", "authorized control rejected")
        try require(row["calls"] as? [String: Int] == ["host": 1, "filter": 1], "protected callback or missing positive callback")
        try require(row["dependencies"] as? Int == 0, "protected partial acquired dependency")
        let inspection = row["inspection"] as? [String: [String]]
        try require(inspection?["roots"] == ["h"] && inspection?["filters"] == ["review_probe"] &&
                    inspection?["partials"] == [], "protected inspection or missing positive inspection")
        let rejected = Input(id: "crossing", sourceBytes: Array("{{ 'open {{ h.v | review_probe }}".utf8), mode: mode.rawValue)
        let failure = try await observe(rejected, variant: "combined")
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
                var parser = try SPParser(input, mode: mode, checkpoint: { current, work in
                    if current == phase && work >= workThreshold {
                        gate.reached.signal()
                        gate.resume.wait()
                    }
                })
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
                evidence.append(["mode": mode.rawValue, "phase": phase.label, "outcome": "CancellationError"])
            }
        }
    }
    do {
        _ = try SPParser("é", mode: .lax, limits: LiquidLimits(sourceBytes: 1))
        throw ProbeFailure(detail: "source capacity ignored")
    } catch LiquidError.limitExceeded(let limit) {
        try require(limit == "sourceBytes", "changed capacity identity")
    }
    do {
        let input = "{{ visible.v | visible_probe }}"
        var parser = try SPParser(input, mode: .strict2, workCeiling: input.utf8.count + 4)
        _ = try parser.parse()
        throw ProbeFailure(detail: "work exhaustion published AST")
    } catch LiquidError.limitExceeded(let limit) {
        try require(limit == "parseWork", "work exhaustion error identity")
        evidence.append(["outcome": "parseWork", "publishedAST": false, "calls": [:] as [String: Int]])
    }
    let protected = "{{ hidden.v | hidden_probe }}{% render 'p' %}"
    let literal = "{{ \"x " + protected + " \" }}"
    let raw = "{% raw %}" + protected + "{% endraw %}"
    let comment = "{% comment %}{% comment %}" + protected + "{% endcomment %}{% raw %}{% endcomment %}" + protected + "{% endraw %}{% endcomment %}"
    let doc = "{% doc %}" + protected + "{% enddoc %}"
    let inlineOnly = "{% # don't evaluate {{ hidden.v | hidden_probe }} %}"
    let positive = "{{ visible.v | visible_probe }}"
    for mode in ["lax", "strict", "strict2"] {
        let input = literal + raw + comment + doc + inlineOnly + positive
        let row = try await observe(Input(id: "distinct-ownership", sourceBytes: Array(input.utf8), mode: mode), variant: "combined")
        try require(row["calls"] as? [String: Int] == ["independentHost": 1, "independentFilter": 1], "wrong capability identity")
        try require(row["bytes"] as? [UInt8] == Array(("x " + protected + " " + protected + "V").utf8), "protected output bytes")
        let inspection = row["inspection"] as? [String: [String]]
        try require(inspection?["roots"] == ["visible"] && inspection?["filters"] == ["visible_probe"] &&
                    inspection?["partials"] == [] && row["dependencies"] as? Int == 0, "protected inspection")
        let frames = row["frames"] as! [[String: Any]]
        try require(frames.filter { $0["executable"] as? Bool == true }.count == 2, "unexpected executable frame")
        try require((frames.last?["span"] as? [Int]) == [input.utf8.count - positive.utf8.count, input.utf8.count], "positive frame span")
        evidence.append(row)
        let crossing = "{% comment %}{{ ' {% endcomment %}{{ hidden.v | hidden_probe }}"
        let rejected = try await observe(Input(id: "ambiguous-comment", sourceBytes: Array(crossing.utf8), mode: mode), variant: "combined")
        try require(rejected["outcome"] as? String == "syntax" && rejected["calls"] as? [String: Int] == [:], "ambiguous comment gained authority")
        evidence.append(rejected)
    }
    let unknown = "{% if x %}{{ visible.v }}{% endif %}"
    var frameOnly = try SPParser(unknown, mode: .strict2)
    let framed = try frameOnly.frame()
    try require(framed.frames.map(\.kind) == ["if", "output", "endif"], "unknown grammar failed to frame")
    evidence.append(["outcome": "framed-only", "frames": frameRecords(framed.frames)])
    var projectsUnknown = try SPParser(unknown, mode: .strict2)
    let authorizedConditional = try projectsUnknown.parse()
    try require(authorizedConditional.frames.map(\.kind) == ["if", "output", "endif"], "authorized conditional lost source frames")
    let expectedConditionalAST: [Any] = [
        "template", [[
            "if", ["variable", [120]],
            [["output", ["access", ["variable", [118, 105, 115, 105, 98, 108, 101]],
                          ["string", [118]], true],
              ["line": 1, "original": true, "suppressErrorText": false]]],
            [], NSNull(),
            ["line": 1, "original": true, "suppressErrorText": false]
        ]]
    ]
    let actualConditionalAST = astShape(authorizedConditional.template.ast, primaries: true)
    let expectedASTBytes = try JSONSerialization.data(withJSONObject: expectedConditionalAST, options: [.sortedKeys])
    let actualASTBytes = try JSONSerialization.data(withJSONObject: actualConditionalAST, options: [.sortedKeys])
    try require(actualASTBytes == expectedASTBytes, "authorized conditional AST changed")
    evidence.append(["outcome": "authorized conditional AST", "frames": frameRecords(authorizedConditional.frames),
                     "expectedAST": expectedConditionalAST, "actualAST": actualConditionalAST])
    for mode in ["lax", "strict", "strict2"] {
        let witness = "start\r\n{% liquid\r\n  assign x = one | divided_by: zero\r\n  echo one | divided_by: zero\r\n%}"
        let row = try await observe(Input(id: "projection-errors", sourceBytes: Array(witness.utf8), mode: mode), variant: "combined")
        let diagnostics = row["diagnostics"] as? [[String: Any]]
        try require(diagnostics?.compactMap { $0["line"] as? Int } == [3, 4], "assignment or echo lost original source")
        let rendered = String(decoding: row["bytes"] as? [UInt8] ?? [], as: UTF8.self)
        try require(rendered.contains("line 4") && (rendered.contains("line 3") == (mode == "strict2")), "assignment suppression or echo rendering policy")
        evidence.append(row)
        let unicode = try await observe(Input(id: "unicode-identifier", sourceBytes: Array("{{ λ.κ }}".utf8), mode: mode), variant: "combined")
        try require(unicode["bytes"] as? [UInt8] == Array("Unicode".utf8), "Unicode identifier or key changed")
        evidence.append(unicode)
    }
    let admission = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        _ = try SPParser("", mode: .strict2)
    }
    do { _ = try await admission.value; throw ProbeFailure(detail: "cancelled admission succeeded") }
    catch is CancellationError { evidence.append(["outcome": "admission cancelled", "publishedAST": false]) }
    let race = Gate()
    let waiter = Task.detached {
        var parser = try SPParser("text", mode: .strict2, afterCompletion: {
            race.reached.signal()
            race.resume.wait()
        })
        return try parser.parse().work
    }
    let reachedCompletion = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        DispatchQueue.global().async {
            continuation.resume(returning: race.reached.wait(timeout: .now() + 5) == .success)
        }
    }
    waiter.cancel()
    race.resume.signal()
    try require(reachedCompletion, "post-checkpoint control unreachable")
    let completed = try await waiter.value
    try require(completed.last == 1, "final checkpoint was not counted")
    evidence.append(["outcome": "post-checkpoint race permitted"])
    try output(["phaseOrder": SPPhase.allCases.map(\.label), "rows": evidence])
}

private func commentScannerCancellation() async throws {
    var rows: [[String: Any]] = []
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        for quoted in [false, true] {
            let opener = quoted ? "{{ '" : "{{x"
            let closer = quoted ? "' }}" : " }}"
            let source = "{% comment %}" + opener + String(repeating: "é", count: 1024) + closer + "{% endcomment %}"
            let gate = Gate()
            let task = Task.detached {
                var parser = try SPParser(source, mode: mode, checkpoint: { phase, work in
                    if phase == .markers && work == 512 {
                        gate.reached.signal()
                        gate.resume.wait()
                    }
                })
                return try parser.parse().work
            }
            let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                DispatchQueue.global().async {
                    continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
                }
            }
            task.cancel()
            gate.resume.signal()
            try require(reached, "combined comment checkpoint unreachable")
            do { _ = try await task.value; throw ProbeFailure(detail: "cancelled comment published AST") }
            catch is CancellationError {
                rows.append(["mode": mode.rawValue, "state": quoted ? "quote shield" : "apparent output",
                             "work": 512, "outcome": "CancellationError", "publishedAST": false])
            }
        }
    }
    try output(rows)
}

private func commentWorkControls() throws {
    var rows: [[String: Any]] = []
    for size in [32, 128, 512, 2048] {
        let cases: [(String, String, Bool)] = [
            ("dense", "{% comment %}" + String(repeating: "{{}}", count: size) + "{% endcomment %}", true),
            ("independent", String(repeating: "{% comment %}{{x}{% endcomment %}", count: size), true),
            ("marker-free", "{% comment %}{{" + String(repeating: "é", count: size) + "{% endcomment %}", false),
            ("nested-raw", "{% comment %}{% comment %}{% raw %}" +
                String(repeating: "{% endcomment %}{{ hello ", count: size) + "{% endraw %}{% endcomment %}{% endcomment %}", true),
            ("malformed-raw", "{% comment %}{% raw %}" +
                String(repeating: "{% endrawExtra %}", count: size) + "{% endraw {% endcomment %}", false),
        ]
        for (kind, source, accepted) in cases {
            var parser = try SPParser(source, mode: .strict2)
            var success = false
            do { _ = try parser.parse(); success = true }
            catch LiquidError.syntax {}
            try require(success == accepted, "unexpected work witness phase")
            let count = source.utf8.count
            let work = parser.observedWork
            try require(work[0] == count && work[2] <= count && work.reduce(0, +) <= 32 * count + 4096,
                        "counter escaped admitted-source bound")
            if kind == "dense" { try require(work[2] == size, "dense output boundary revisited") }
            rows.append(["kind": kind, "size": size, "sourceBytes": count, "work": work, "accepted": success])
        }
    }
    try output(rows)
}

private struct CommentBoundaryCase: Decodable {
    let id: String
    let sourceBytes: [UInt8]
    let mode: String
    let expected: String
    let expectedBytes: [UInt8]?
}

private func commentBoundaryControls(variant: String, path: String) async throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let fixtures = try JSONDecoder().decode([CommentBoundaryCase].self, from: data)
    try require(Set(fixtures.map(\.id)).count == fixtures.count, "duplicate comment boundary fixture")
    var observations: [[String: Any]] = []
    var failures: [String] = []
    for fixture in fixtures {
        let input = Input(id: fixture.id, sourceBytes: fixture.sourceBytes, mode: fixture.mode)
        var row = try await observe(input, variant: variant)
        let expectedPhase = fixture.expected == "syntax" ? "parse" : "render"
        var passed = row["outcome"] as? String == fixture.expected &&
            row["phase"] as? String == expectedPhase && row["calls"] as? [String: Int] == [:]
        if fixture.expected == "syntax" {
            passed = passed && row["ast"] == nil && row["frames"] == nil
            if fixture.id.contains("/unclosed-before-real-close/") {
                passed = passed && row["reason"] as? String == "Unclosed delimiter '{{'" &&
                    row["line"] as? Int == 1 && row["column"] as? Int == 15
            }
        } else {
            passed = passed && row["bytes"] as? [UInt8] == fixture.expectedBytes &&
                row["dependencies"] as? Int == 0 &&
                (row["diagnostics"] as? [[String: Any]])?.isEmpty == true
            let inspection = row["inspection"] as? [String: [String]]
            passed = passed && inspection?["roots"] == [] && inspection?["filters"] == [] &&
                inspection?["partials"] == []
        }
        if !passed { failures.append(fixture.id) }
        row["expected"] = fixture.expected
        row["passed"] = passed
        observations.append(row)
    }
    try output(["rows": observations, "failures": failures])
    try require(failures.isEmpty, "comment boundary regressions: \(failures.joined(separator: ", "))")
}


private func expressionResourceControls() async throws {
    var rows: [[String: Any]] = []
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        for kind in ["identifier", "literal", "integer", "wide-args", "overflow"] {
            for size in [32, 256, 2048] {
                let source = try benchmarkSource(kind, size)
                var parser = try SPParser(source, mode: mode)
                let bytes = source.utf8.count
                var outcome = "accepted"
                do { _ = try parser.parse() }
                catch LiquidError.syntax { outcome = "syntax" }
                try require(outcome == (kind == "overflow" && size > 308 ? "syntax" : "accepted"),
                            "unexpected expression scaling outcome")
                let work = parser.observedWork
                try require(work[0] == bytes && work[3] <= 8 * bytes + 16, "expression work escaped bound")
                rows.append(["kind": kind, "mode": mode.rawValue, "sourceBytes": bytes,
                             "size": size, "work": work, "outcome": outcome])
            }
        }
        for depth in [4, 14, 15, 16, 32, 63, 64, 127, 128, 130] {
            let source = try benchmarkSource("deep-keys", depth)
            for capacity in [16, 64, 128] {
                var parser = try SPParser(source, mode: mode, limits: LiquidLimits(nestingDepth: capacity))
                var outcome = "accepted"
                do { _ = try parser.parse() }
                catch LiquidError.limitExceeded("nestingDepth") { outcome = "nestingDepth" }
                try require(outcome == (depth + 1 > capacity ? "nestingDepth" : "accepted"),
                            "wrong bounded expression depth")
                rows.append(["kind": "deep-keys", "mode": mode.rawValue, "depth": depth,
                             "maxDepth": capacity, "work": parser.observedWork, "outcome": outcome])
            }
        }
        let input = try benchmarkSource("identifier", 2048)
        var baseline = try SPParser(input, mode: mode)
        let work = try baseline.parse().work
        var exhausted = try SPParser(input, mode: mode,
                                     workCeiling: work[0] + work[1] + 65)
        do { _ = try exhausted.parse(); throw ProbeFailure(detail: "work exhaustion published AST") }
        catch LiquidError.limitExceeded("parseWork") {
            try require(exhausted.observedWork[3] > 0, "work control never entered expression")
            rows.append(["kind": "exhaustion", "mode": mode.rawValue, "work": exhausted.observedWork,
                         "outcome": "parseWork", "publishedAST": false])
        }
        for kind in ["identifier", "literal", "integer", "wide-args", "overflow"] {
            let source = try benchmarkSource(kind, 2048)
            let gate = Gate()
            let task = Task.detached {
                var parser = try SPParser(source, mode: mode, checkpoint: { phase, work in
                    if phase == .expression && work == 512 {
                        gate.reached.signal()
                        gate.resume.wait()
                    }
                })
                return try parser.parse().work
            }
            let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                DispatchQueue.global().async {
                    continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
                }
            }
            task.cancel()
            gate.resume.signal()
            try require(reached, "expression cancellation checkpoint unreachable")
            do { _ = try await task.value; throw ProbeFailure(detail: "cancelled expression published AST") }
            catch is CancellationError {
                rows.append(["kind": kind, "mode": mode.rawValue, "work": 512,
                             "outcome": "CancellationError", "publishedAST": false])
            }
        }
    }
    try output(rows)
}


private func grammarResourceControls() async throws {
    var rows: [[String: Any]] = []
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        for kind in ["range-endpoint", "wide-named", "long-pipeline"] {
            for size in [64, 256, 1024] {
                let source = try benchmarkSource(kind, size)
                var complete = try SPParser(source, mode: mode)
                let work = try complete.parse().work
                let bytes = source.utf8.count
                try require(work[0] == bytes && work[3] <= 8 * bytes + 16, "grammar work bound")
                rows.append(["kind": kind, "mode": mode.rawValue, "size": size, "sourceBytes": bytes,
                             "outcome": "accepted", "work": work])
                if size != 1024 { continue }

                var exhausted = try SPParser(source, mode: mode, workCeiling: work[0] + work[1] + work[2] + work[4] + 64)
                do { _ = try exhausted.parse(); throw ProbeFailure(detail: "grammar exhaustion published AST") }
                catch LiquidError.limitExceeded("parseWork") {
                    try require(exhausted.observedWork[3] > 0, "exhaustion did not enter grammar")
                    rows.append(["kind": kind, "mode": mode.rawValue, "outcome": "parseWork",
                                 "work": exhausted.observedWork, "publishedAST": false])
                }

                let gate = Gate()
                let task = Task.detached {
                    var parsed = try SPParser(source, mode: mode, checkpoint: { phase, work in
                        if phase == .expression && work == 512 {
                            gate.reached.signal()
                            gate.resume.wait()
                        }
                    })
                    return try parsed.parse().work
                }
                let reached = await withCheckedContinuation { (resume: CheckedContinuation<Bool, Never>) in
                    DispatchQueue.global().async {
                        resume.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
                    }
                }
                task.cancel()
                gate.resume.signal()
                try require(reached, "grammar cancellation checkpoint unreachable")
                do { _ = try await task.value; throw ProbeFailure(detail: "cancelled grammar published AST") }
                catch is CancellationError {
                    rows.append(["kind": kind, "mode": mode.rawValue, "outcome": "CancellationError",
                                 "work": 512, "publishedAST": false])
                }
            }
        }
        let deep = "{{ (bounds" + String(repeating: "['lo']", count: 40) + "..1) }}"
        var constrained = try SPParser(deep, mode: mode, limits: LiquidLimits(nestingDepth: 32))
        do { _ = try constrained.parse(); throw ProbeFailure(detail: "deep endpoint published AST") }
        catch LiquidError.limitExceeded("nestingDepth") {
            rows.append(["kind": "deep-range", "mode": mode.rawValue, "outcome": "nestingDepth",
                         "work": constrained.observedWork, "publishedAST": false])
        }
        let malformed = "{{ 'x' | grammar_probe: key: 1" + String(repeating: ", key: 2", count: 1024) + ",, }}"
        var invalid = try SPParser(malformed, mode: mode)
        do { _ = try invalid.parse(); throw ProbeFailure(detail: "malformed pipeline published AST") }
        catch LiquidError.syntax {
            rows.append(["kind": "wide-invalid", "mode": mode.rawValue, "outcome": "syntax",
                         "work": invalid.observedWork, "publishedAST": false])
        }
    }
    try output(rows)
}

private func conditionResourceControls() async throws {
    var rows: [[String: Any]] = []
    let limits = LiquidLimits(nestingDepth: 128)
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        for size in [4, 16, 64, 128] {
            let source = "{% if " + String(repeating: "true and ", count: size - 1) + "true %}"
            var parser = try SPParser(source, mode: mode, limits: limits)
            let result = try parser.conditionHarness()
            try require(result.work[3] <= 12 * source.utf8.count + 32, "condition work bound")
            let rendered = try await LiquidEngine(limits: limits).render(result.template)
            try require(rendered == "T", "bounded chain rendered incorrectly")
            rows.append(["mode": mode.rawValue, "kind": "chain", "size": size,
                         "outcome": "accepted", "work": result.work, "outputBytes": Array(rendered.utf8)])
        }
        let tooDeep = "{% if " + String(repeating: "true and ", count: 128) + "true %}"
        var constrained = try SPParser(tooDeep, mode: mode, limits: limits)
        do { _ = try constrained.conditionHarness(); throw ProbeFailure(detail: "deep chain published AST") }
        catch LiquidError.limitExceeded("nestingDepth") {
            rows.append(["mode": mode.rawValue, "kind": "deep-chain", "outcome": "nestingDepth",
                         "publishedAST": false, "work": constrained.observedWork])
        }
        let input = "{% if " + String(repeating: "true and ", count: 63) + "true %}"
        let ceiling = input.utf8.count * 2 + 20
        var exhausted = try SPParser(input, mode: mode, limits: limits, workCeiling: ceiling)
        do { _ = try exhausted.conditionHarness(); throw ProbeFailure(detail: "condition exhaustion published AST") }
        catch LiquidError.limitExceeded("parseWork") {
            rows.append(["mode": mode.rawValue, "kind": "work", "outcome": "parseWork",
                         "publishedAST": false, "work": exhausted.observedWork])
        }
        for stage in ["comparison", "construction", "validation"] {
            let gate = Gate()
            let comparison = "{% if " + String(repeating: "x", count: 1024) + " == 1 %}"
            let conditionSource = stage == "comparison" ? comparison : input
            let task = Task.detached {
                var parser = try SPParser(conditionSource, mode: mode, limits: limits,
                    checkpoint: { phase, work in
                        if stage == "comparison" && phase == .expression && work >= 512 {
                            gate.reached.signal()
                            gate.resume.wait()
                        }
                    },
                    conditionCheckpoint: { current, count in
                        if current == stage && count == 32 {
                            gate.reached.signal()
                            gate.resume.wait()
                        }
                    })
                return try parser.conditionHarness().work
            }
            let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                DispatchQueue.global().async {
                    continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
                }
            }
            task.cancel()
            gate.resume.signal()
            try require(reached, "condition cancellation checkpoint unreachable")
            do { _ = try await task.value; throw ProbeFailure(detail: "cancelled condition published AST") }
            catch is CancellationError {
                rows.append(["mode": mode.rawValue, "kind": stage, "outcome": "CancellationError",
                             "publishedAST": false])
            }
        }
    }
    try output(rows)
}

private func conditionRuntimeControls() async throws {
    var rows: [[String: Any]] = []
    for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
        let calls = Calls()
        let host = LiquidHostObject("cap", properties: [LiquidHostProperty("v") {
            calls.hit("cap")
            return true
        }])
        var skipped = try SPParser("{% if true or cap.v %}", mode: mode)
        var literal = try SPParser("{% if true or false %}", mode: mode)
        let engine = LiquidEngine()
        let skippedTemplate = try skipped.conditionHarness().template
        let literalTemplate = try literal.conditionHarness().template
        let hostOutput = try await engine.render(skippedTemplate, hostObjects: [host])
        let context: LiquidObject = ["cap": ["v": true]]
        let a = try await engine.renderWithMetrics(skippedTemplate, context: context)
        let b = try await engine.renderWithMetrics(literalTemplate, context: context)
        try require(hostOutput == "T" && a.output == "T" && b.output == "T" && calls.snapshot().isEmpty,
                    "short circuit invoked skipped host")
        try require(a.metrics.renderSteps == b.metrics.renderSteps, "skipped operand charged work")
        rows.append(["mode": mode.rawValue, "outcome": "skipped", "calls": calls.snapshot(),
                     "renderSteps": a.metrics.renderSteps, "literalSteps": b.metrics.renderSteps])

        let gate = Gate()
        let paused = LiquidHostObject("pause", properties: [LiquidHostProperty("v") {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    gate.reached.signal()
                    gate.resume.wait()
                    continuation.resume()
                }
            }
            try Task.checkCancellation()
            return true
        }])
        var parser = try SPParser("{% if true and pause.v %}", mode: mode)
        let template = try parser.conditionHarness().template
        let task = Task.detached { try await engine.renderWithDiagnostics(template, hostObjects: [paused]) }
        let reached = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async {
                continuation.resume(returning: gate.reached.wait(timeout: .now() + 5) == .success)
            }
        }
        task.cancel()
        gate.resume.signal()
        try require(reached, "evaluated host cancellation not reached")
        do { _ = try await task.value; throw ProbeFailure(detail: "cancelled condition rendered") }
        catch is CancellationError {
            rows.append(["mode": mode.rawValue, "outcome": "CancellationError", "publishedOutput": false])
        }
        let bounded = LiquidEngine(limits: LiquidLimits(renderSteps: 1))
        do {
            _ = try await bounded.render(template, hostObjects: [paused])
            throw ProbeFailure(detail: "exhausted condition rendered")
        } catch LiquidError.limitExceeded("renderSteps") {
            rows.append(["mode": mode.rawValue, "outcome": "renderSteps", "publishedOutput": false])
        }
    }
    try output(rows)
}

private func benchmarkSource(_ kind: String, _ n: Int) throws -> String {
    switch kind {
    case "range-endpoint": return "{{ (" + String(repeating: "z", count: n) + ".lo..b.hi) }}"
    case "wide-named": return "{{ 'x' | grammar_probe: p: 1" + (0..<n).map { ", n" + String($0) + ": bounds[left]" }.joined() + " }}"
    case "long-pipeline": return "{{ 'x'" + String(repeating: " | append: 'a'", count: n) + " }}"
    case "range-match": return String(repeating: "{{ (-2..2) | size }}", count: n)
    case "filter-match": return String(repeating: "{{ false | default: 'x', allow_false: true | append: 'y' }}", count: n)
    case "combining": return "A{% comment %}{{x}}" + String(repeating: "\u{0301}", count: n) + " endcomment {% endcomment %}B"
    case "combining-accepted":
        return "A{% comment %}{{x" + String(repeating: "\u{0301}", count: n) + "}}{% endcomment %}B"
    case "combining-rejected":
        return "A{% comment %}" + String(repeating: "\u{0301}", count: n) + "{% endcommentExtra %}"
    case "two-region":
        let marks = String(repeating: "\u{0301}", count: n)
        return "A{% comment %}{{x}}" + marks + " x " + marks + " endcomment {% endcomment %}B"
    case "dense": return "{% comment %}" + String(repeating: "{{}}", count: n) + "{% endcomment %}"
    case "marker-free": return "A{% comment %}{{x " + String(repeating: "é", count: n) + "{% endcomment %}B"
    case "independent": return String(repeating: "A{% comment %}{{x}}{% endcomment %}B", count: n)
    case "ordinary": return String(repeating: "Hello {{ name | upcase }}! ", count: n)
    case "identifier": return "{{ " + String(repeating: "identifier", count: n) + " }}"
    case "literal": return "{{ '" + String(repeating: "é", count: n) + "' }}"
    case "integer": return "{{ " + String(repeating: "0", count: n) + "17 }}"
    case "wide-args": return "{{ 's' | append: key" + String(repeating: ", keys[k]", count: n) + " }}"
    case "overflow": return "{{ " + String(repeating: "9", count: n) + ".5 }}"
    case "deep-keys": return "{{ " + String(repeating: "a[", count: n) + "'k'" + String(repeating: "]", count: n) + " }}"
    default: throw ProbeFailure(detail: "unknown benchmark case")
    }
}

private func benchmark(_ args: [String]) throws {
    let variant = args[0], kind = args[1], size = Int(args[2])!
    try require(variant == "oracle" || variant == "combined", "unknown SP01.1 timing variant")
    let source = try benchmarkSource(kind, size)
    let clocked = args.last != "unclocked"
    let start = clocked ? DispatchTime.now().uptimeNanoseconds : 0
    var row: [String: Any] = [:]
    do {
        let template: LiquidTemplate
        if variant == "combined" {
            let invocation = try SONativeInvocation(text: source, name: "root", limits: .default)
            let result = try invocation.finish(mode: .lax)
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


private struct PrimaryFixture: Decodable {
    let id: String
    let sourceBytes: [UInt8]
    let mode: String
    let expected: String
    let expectedBytes: [UInt8]?
    let expectedCalls: [String: Int]
    let observationOnly: Bool?
    let legacyOnly: Bool?
    let trace: [String]?
    let contextJSON: String?
    let representative: Bool?
    let expectedDiagnostics: [String]?
}

private func primaryControls(_ variant: String, path: String, lookup: Bool = false, profile: ProbeProfile = .standard) async throws {
    let fixtures = try JSONDecoder().decode([PrimaryFixture].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    var rows: [[String: Any]] = []
    var failures: [String] = []
    for fixture in fixtures {
        if lookup && variant == "combined" && fixture.legacyOnly == true {
            rows.append(["id": fixture.id, "mode": fixture.mode, "outcome": "not-executed",
                         "reason": "legacy conditional grammar"])
            continue
        }
        var row = try await observe(Input(id: fixture.id, sourceBytes: fixture.sourceBytes, mode: fixture.mode),
                                    variant: variant, primaryBindings: true, lookupBindings: lookup, profile: profile, contextJSON: fixture.contextJSON,
                                    representative: fixture.representative ?? false)
        let diagnostics = (row["diagnostics"] as? [[String: Any]])?.compactMap { $0["message"] as? String }
        let expectedDiagnostics = fixture.expectedDiagnostics ??
            (profile == .condition && fixture.expected == "output" ? [] : nil)
        let passed = row["outcome"] as? String == fixture.expected &&
            row["bytes"] as? [UInt8] == fixture.expectedBytes && row["calls"] as? [String: Int] == fixture.expectedCalls &&
            (fixture.trace == nil || row["trace"] as? [String] == fixture.trace) &&
            (expectedDiagnostics == nil || diagnostics == expectedDiagnostics)
        if fixture.observationOnly == true {
            row["observationOnly"] = true
        } else if !passed {
            failures.append(fixture.id)
        }
        row["expected"] = fixture.expected
        row["passed"] = passed
        rows.append(row)
    }
    try output(["rows": rows, "failures": failures])
    if variant == "combined" || lookup || profile == .numeric { try require(failures.isEmpty, "primary or lookup assertions failed") }
}


private func lookupBenchmark(_ args: [String]) async throws {
    try require(args.count >= 2, "expected lookup-benchmark <workload> <count>")
    guard let count = Int(args[1]), (1...4_096).contains(count) else { throw ProbeFailure(detail: "invalid lookup workload size") }
    let fragment: String
    switch args[0] {
    case "standard": fragment = "{{ obj.color }}{{ obj.child.leaf }}{{ obj['a.b'] }}"
    case "computed-empty": fragment = "{{ obj[key] }}"
    case "literal-empty": fragment = "{{ obj[''] }}"
    default: throw ProbeFailure(detail: "unknown lookup timing workload")
    }
    let source = String(repeating: fragment, count: count)
    let parsed = try LiquidTemplate(source, syntaxMode: .strict2)
    let engine = LiquidEngine()
    let context: LiquidObject = ["obj": ["": "v", "color": "c", "child": ["leaf": "l"], "a.b": "d"], "key": ""]
    let clocked = args.last != "unclocked"
    let start = clocked ? DispatchTime.now().uptimeNanoseconds : 0
    let result = try await engine.renderWithMetrics(parsed, context: context)
    let elapsed = clocked ? DispatchTime.now().uptimeNanoseconds - start : nil
    var usage = rusage()
    #if os(Linux)
    let measured = getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
    let unit = "KiB"
    #else
    let measured = getrusage(RUSAGE_SELF, &usage)
    let unit = "bytes"
    #endif
    try require(measured == 0, "getrusage failed")
    var row: [String: Any] = ["sourceBytes": source.utf8.count, "outputBytes": Array(result.output.utf8),
                              "renderSteps": result.metrics.renderSteps, "maxRSS": usage.ru_maxrss, "maxRSSUnit": unit]
    if let elapsed { row["elapsedNanoseconds"] = elapsed }
    try output(row)
}

@main struct SourceParserProbe {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("SP02.1 probe failed: \(error)\n".utf8))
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
            for fixture in inputs {
                do { rows.append(try await observe(fixture, variant: args[1])) }
                catch { rows.append(["id":fixture.id, "mode":fixture.mode, "outcome":"operational", "error":String(describing:error)]) }
            }
            try output(rows)
        case "grammar-resources":
            try await grammarResourceControls()
        case "condition-resources":
            try await conditionResourceControls()
        case "condition-runtime":
            try await conditionRuntimeControls()
        case "expression-resources":
            try await expressionResourceControls()
        case "numeric", "grammar", "condition":
            try require(args.count == 3, "expected profile <variant> <fixtures>")
            let profile: ProbeProfile = args[0] == "numeric" ? .numeric : args[0] == "condition" ? .condition : .grammar
            try await primaryControls(args[1], path: args[2], profile: profile)
        case "lookup":
            try require(args.count == 3, "expected lookup <variant> <fixtures>")
            try await primaryControls(args[1], path: args[2], lookup: true)
        case "lookup-benchmark":
            try await lookupBenchmark(Array(args.dropFirst()))
        case "primary":
            try require(args.count == 3, "expected primary <variant> <fixtures>")
            try await primaryControls(args[1], path: args[2])
        case "comment-cancellation":
            try await commentScannerCancellation()
        case "comment-work":
            try commentWorkControls()
        case "comment-boundaries":
            try require(args.count == 3, "expected comment-boundaries <variant> <fixtures>")
            try await commentBoundaryControls(variant: args[1], path: args[2])
        case "benchmark":
            try benchmark(Array(args.dropFirst()))
        default:
            throw ProbeFailure(detail: "expected controls, observe or benchmark")
        }
    }
}
