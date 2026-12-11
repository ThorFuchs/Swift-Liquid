// SPDX-License-Identifier: Apache-2.0
// Experimental shared-boundary controls, not linked by Liquid.
import Foundation
import Synchronization
#if os(Linux)
import Glibc
#else
import Darwin
#endif
private final class Trace: Sendable {
    private let events = Mutex<[String]>([])
    func hit(_ value: String) { events.withLock { $0.append(value) } }
    func take() -> [String] { events.withLock { let result = $0; $0.removeAll(); return result } }
}
private struct CheckFailure: Error { let message: String }
private func require(_ value: Bool, _ why: String) throws { if !value { throw CheckFailure(message: why) } }
@main struct FrameTapeControls {
    static func main() async throws {

        // Historical-only SPParser/fused comparisons remain on the exact
        // pre-cutover anchor. The current controls use the actual native
        // source and an independent frozen production oracle.
        let input = "A{{- 'x' -}} B{% comment %}{{ hidden.v }}{% endcomment %}"
        let admitted = try SONativeSourceAdmission.admit(input, limit: LiquidLimits.default.sourceBytes)
        var budget = SPBudget(bytes: admitted.byteCount, ceiling: nil, checkpoint: nil)
        let tape = try SOFrameTape.nativeFraming(admission: admitted, name: "root", limits: .default, budget: &budget)
        let source = tape.sourceBuffer
        try require(tape.partCount == 4, "part count")
        let part = try tape.part(at: 1)
        let comment = try tape.part(at: 3)
        let tail = try tape.part(at: 2)
        let event = try tape.event(at: part.frame)
        try require(event.role == .output && event.leftTrim && event.rightTrim, "output trim ownership")
        let owned = try tape.ownedPayload(frame: part.frame, source: source)
        var reader = try SOExpressionReader(source: source, payload: owned, mode: .lax, depthLimit: 128, budget: budget, completeOutput: true)
        guard case .success = try reader.expression(allowEmpty: true) else { throw CheckFailure(message: "owned output failed") }
        do { _ = try owned.child(0..<source.bytes.count, source: source); throw CheckFailure(message: "unbounded child accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try tape.ownedPayload(frame: comment.frame, source: source); throw CheckFailure(message: "comment issued grammar") }
        catch SPFailure.invalidOwnership { }
        do { _ = try tape.executablePayload(frame: comment.frame, source: source); throw CheckFailure(message: "comment issued executable span") }
        catch SPFailure.invalidOwnership { }
        try require(try tape.effectiveText(part: tail, source: source).map { source.value($0.range).string } == "B", "effective text")
        var foreignBudget = SPBudget(bytes: admitted.byteCount, ceiling: nil, checkpoint: nil)
        let foreign = try SOFrameTape.nativeFraming(admission: admitted, name: "foreign", limits: .default, budget: &foreignBudget)
        do { _ = try foreign.effectiveText(part: tail, source: foreign.sourceBuffer); throw CheckFailure(message: "foreign part accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try SOExpressionReader(source: foreign.sourceBuffer, payload: owned, mode: .lax, depthLimit: 128, budget: foreignBudget, completeOutput: true); throw CheckFailure(message: "foreign source accepted") }
        catch SPFailure.invalidOwnership { }
        for text in ["", "plain ASCII", "é\r\nα\rZ\nQ", String(repeating: "e\u{0301}", count: 300)] {
            let admission = try SONativeSourceAdmission.admit(text, limit: LiquidLimits.default.sourceBytes)
            var work = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
            let native = try SOFrameTape.nativeFraming(admission: admission, name: "native-text", limits: .default, budget: &work)
            let buffer = native.sourceBuffer
            var referenceBudget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let reference = try SPSourceBuffer(text, name: "coordinates", budget: &referenceBudget)
            try require(buffer.bytes == Array(text.utf8) && native.partCount == (text.isEmpty ? 0 : 1), "native text custody")
            for offset in 0...text.utf8.count where reference.span(offset, offset) != nil {
                let position = try native.coordinates(at: offset, source: buffer)
                try require(position.line == reference.line(at: offset) && position.column == reference.column(at: offset), "native scalar coordinates")
            }
        }

        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (template, expected) in [("A{{ 'x' }}B", "AxB"),
                                         ("{% if true %}yes{% else %}no{% endif %}", "yes"),
                                         ("{% if true %}{% if false %}no{% else %}yes{% endif %}{% endif %}", "yes"),
                                         ("A {{- 'x' -}} B", "AxB"),
                                         ("{{ '}}' }}", "}}") ] {
                let invocation = try SONativeInvocation(text: template, name: "native", limits: .default)
                let result = try invocation.finish(mode: mode)
                let output = try await LiquidEngine().render(result.template)
                try require(output.utf8.elementsEqual(expected.utf8), "native tagged output")
                let previous = try historicalTemplate(template, syntaxMode: mode)
                try require(try await LiquidEngine().render(previous).utf8.elementsEqual(output.utf8), "native tagged comparison")
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (template, expected) in [("A{% raw %}{{ h.v }}{% endraw %}B", "A{{ h.v }}B"),
                                         ("A{% comment %}before {% comment %}inside{% endcomment %} after{% endcomment %}B", "AB"),
                                         ("A{% comment %}{% raw %}{{ protected.v }}{% endraw %}{% endcomment %}B", "AB"),
                                         // R5: both frozen legacy and pinned Ruby
                                         // retain the raw body's original spaces.
                                         // The prototype's "AxB" was a cutover regression.
                                         ("A{%- raw -%} x {%- endraw -%} B", "A x B"),
                                         ("> {%- raw -%} inner {%- endraw -%} <", "> inner <"),
                                         ("> {%- raw -%} inner {%- endraw %} <", "> inner  <"),
                                         ("{% comment %}\n  {% comment\n    {% assign foo = 1 %}\n  {% endcomment\n  {% assign foo = 1 %}\n{% endcomment %}", ""),
                                         ("{% comment %}\n  {% assign a = 123 {% comment %}\n{% endcomment %}", "")] {
                let invocation = try SONativeInvocation(text: template, name: "native-opaque", limits: .default)
                let actual = try invocation.finish(mode: mode)
                let output = try await LiquidEngine().render(actual.template)
                try require(output.utf8.elementsEqual(expected.utf8), "native opaque output")
                let old = try historicalTemplate(template, syntaxMode: mode)
                let oldOutput = try await LiquidEngine().render(old)
                let product = try LiquidTemplate(template, syntaxMode: mode)
                let productOutput = try await LiquidEngine().render(product)
                try require(oldOutput.utf8.elementsEqual(output.utf8) &&
                            productOutput.utf8.elementsEqual(output.utf8),
                            "native opaque comparison mode=\(mode) source=\(template.debugDescription) native=\(output.debugDescription) historical=\(oldOutput.debugDescription) public=\(productOutput.debugDescription)")
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            let trace = Trace()
            let hosts = [LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return "H" }]),
                         LiquidHostObject("live", properties: [LiquidHostProperty("v") { trace.hit("live"); return "L" }])]
            let template = "A{% comment %}{{ hidden.v }}{% endcomment %}{{ live.v }}"
            let invocation = try SONativeInvocation(text: template, name: "native-ownership", limits: .default)
            let parsed = try invocation.finish(mode: mode)
            let engine = LiquidEngine()
            let inspection = try engine.inspect(parsed.template)
            let output = try await engine.render(parsed.template, hostObjects: hosts)
            try require(output == "AL" && trace.take() == ["live"] && !inspection.variableRoots.contains("hidden") && inspection.variableRoots.contains("live"), "native opaque host ownership")
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for template in ["A{% # hidden.v {{ x }} %}B", "A{% comment %}{% assign x = 'endcomment' %}inert{% endcomment %}B"] {
                let invocation = try SONativeInvocation(text: template, name: "native-inert", limits: .default)
                let actual = try invocation.finish(mode: mode)
                let result = try await LiquidEngine().render(actual.template)
                let old = try historicalTemplate(template, syntaxMode: mode)
                let oldOutput = try await LiquidEngine().render(old)
                try require(result == "AB" && oldOutput == result, "native inert tags")
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            let template = "A{% doc %}{{ hidden.v }}{% enddoc %}B"
            let invocation = try SONativeInvocation(text: template, name: "native-doc", limits: .default)
            let actual = try invocation.finish(mode: mode)
            let result = try await LiquidEngine().render(actual.template)
            let old = try historicalTemplate(template, syntaxMode: mode)
            let oldOutput = try await LiquidEngine().render(old)
            try require(result == "AB" && oldOutput == result, "native doc region")
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (template, expected) in [("A{% liquid\n assign x = 'ok'\n echo x\n %}B", "AokB"),
                                         ("{% liquid\n if true\n echo 'yes'\n else\n echo 'no'\n endif\n %}", "yes"),
                                         ("{% liquid\n comment\n echo hidden.v\n endcomment\n echo 'ok'\n %}", "ok"),
                                         ("{% liquid\n echo '%}'\n %}", "%}")] {
                let invocation = try SONativeInvocation(text: template, name: "native-liquid", limits: .default)
                let actual = try invocation.finish(mode: mode)
                let result = try await LiquidEngine().render(actual.template)
                let old = try historicalTemplate(template, syntaxMode: mode)
                let oldOutput = try await LiquidEngine().render(old)
                try require(result.utf8.elementsEqual(expected.utf8) && oldOutput.utf8.elementsEqual(result.utf8), "native multiline liquid")
            }
        }
        // W1.2B-R4: bounded multiline opaque and rejection-only owners.
        // Keep the existing primary FrameTape control identity and counters.
        var liquidOpaque = 0, liquidNumeric = 0, liquidRefusals = 0, liquidBudget = 0
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for profile: LiquidExtensionProfile in [.standard, .closedSystemV1] {
                for kind in ["doc", "raw"] {
                    let source = "A{% liquid\n \(kind)\n echo hidden.v\n end\(kind)\n echo live.v\n%}B"
                    let expected = kind == "doc" ? "ALB" : "A\n{{ hidden.v }}\nLB"
                    let invocation = try SONativeInvocation(text: source, name: "r4-liquid-opaque", limits: .default)
                    let result = try invocation.finish(mode: mode, extensionProfile: profile)
                    try require(result.template.source.utf8.elementsEqual(source.utf8), "liquid opaque source custody")
                    let old = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile)
                    let trace = Trace()
                    let hosts = [LiquidHostObject("hidden", properties: [LiquidHostProperty("v") {
                        trace.hit("hidden"); return "H"
                    }]), LiquidHostObject("live", properties: [LiquidHostProperty("v") {
                        trace.hit("live"); return "L"
                    }])]
                    let engine = LiquidEngine()
                    let previous = try await engine.render(old, hostObjects: hosts)
                    let previousCalls = trace.take()
                    let output = try await engine.render(result.template, hostObjects: hosts)
                    let calls = trace.take()
                    let inspection = try engine.inspect(result.template)
                    let legacyInspection = try engine.inspect(old)
                    try require(output == expected && previous == expected &&
                                previousCalls == ["live"] && calls == previousCalls &&
                                inspection.variableRoots == legacyInspection.variableRoots &&
                                inspection.variableRoots == ["live"] &&
                                inspection.filterNames.isEmpty &&
                                inspection.literalPartialNames.isEmpty && !inspection.hasDynamicPartials,
                                "multiline opaque output, inspection, or callbacks")
                    let tape = result.tape, buffer = tape.sourceBuffer
                    let protected = try (0..<tape.frameCount).filter { index in
                        let event = try tape.event(at: index)
                        return event.protection == (kind == "doc" ? .doc : .raw)
                    }
                    try require(protected.count == 1, "expected exactly one protected multiline owner")
                    guard let index = protected.first else { throw CheckFailure(message: "missing protected owner") }
                    let owner = try tape.event(at: index)
                    guard let parent = owner.parent else { throw CheckFailure(message: "missing liquid parent") }
                    let parentEvent = try tape.event(at: parent)
                    try require(parentEvent.role == .liquid && owner.payload == nil &&
                                owner.role == (kind == "doc" ? .opaque : .raw) &&
                                buffer.value(owner.body).string == " echo hidden.v\n" &&
                                buffer.value(owner.complete).string == " \(kind)\n echo hidden.v\n end\(kind)",
                                "original protected owner spans")
                    let childCount = try (0..<tape.frameCount).filter { try tape.event(at: $0).parent == index }.count
                    try require(childCount == 0, "inert echo must not mint a child")
                    do {
                        _ = try tape.ownedPayload(frame: index, source: buffer)
                        throw CheckFailure(message: "protected liquid owner issued payload")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        _ = try tape.executablePayload(frame: index, source: buffer)
                        throw CheckFailure(message: "protected liquid owner issued executable span")
                    } catch SPFailure.invalidOwnership { }
                    let exactWork = result.work.reduce(0, +)
                    let exact = try SONativeInvocation(text: source, name: "r4-liquid-work", limits: .default,
                                                       workCeiling: exactWork)
                    let exactResult = try exact.finish(mode: mode, extensionProfile: profile)
                    try require(exactResult.work == result.work, "liquid opaque exact budget differs")
                    do {
                        let limited = try SONativeInvocation(text: source, name: "r4-liquid-work-less", limits: .default,
                                                             workCeiling: exactWork - 1)
                        _ = try limited.finish(mode: mode, extensionProfile: profile)
                        throw CheckFailure(message: "liquid opaque one-less budget published AST")
                    } catch LiquidError.limitExceeded(let name) {
                        try require(name == "parseWork", "liquid opaque wrong exhaustion identity")
                    }
                    liquidBudget += 1
                    liquidOpaque += 1
                }
                let prefix = "é😀{% liquid\n  "
                let numericSource = prefix + "7\n  echo value\n%}TAIL"
                let identity = DiagnosticSourceIdentity.partial(ScalarKey("e\u{301}"))
                let legacyError: LiquidError
                do {
                    _ = try historicalTemplate(numericSource, syntaxMode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "legacy numeric line unexpectedly admitted")
                } catch let error as LiquidError { legacyError = error }
                do {
                    let invocation = try SONativeInvocation(text: numericSource, name: "r4-liquid-numeric",
                                                            diagnosticIdentity: identity, limits: .default)
                    _ = try invocation.finishRetainingDiagnostics(mode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "numeric line published AST")
                } catch let diagnostic as SONativeDiagnostic {
                    guard case .liquidLineUnexpectedNumber(let value, let offset, let projectedLine) = diagnostic.reason,
                          let projected = diagnostic.projected() as? LiquidError,
                          case .syntax(let message, let line, let column) = projected,
                          case .syntax(let oldMessage, let oldLine, let oldColumn) = legacyError else {
                        throw CheckFailure(message: "numeric line wrong typed rejection")
                    }
                    try require(diagnostic.sourceIdentity == identity && value == 7 &&
                                offset == prefix.utf8.count && message == "Unexpected token: number(7.0)" &&
                                projectedLine == 1 && line == 1 && column == 4 &&
                                message == oldMessage && line == oldLine && column == oldColumn,
                                "numeric line original offset vs legacy presentation")
                }
                liquidNumeric += 1
                // Retain genuine malformed-boundary refusals. The three
                // former proof-boundary refusals (raw assignment, preceding
                // echo, numeric after echo) are now tested below against the
                // measured compatibility/rejection contract.
                for source in [
                    "{% liquid\n doc invalid\n echo hidden.v\n enddoc\n echo value\n%}",
                    "{% liquid\n raw\n echo hidden.v\n enddoc\n echo value\n%}",
                    "{% liquid\n raw\n echo hidden.v\n endraw\n echo value $junk\n%}",
                    "{% liquid\n 7\n echo value $junk\n%}",
                    "{% liquid\n 7\n echo value\n%}{{ $junk }}"
                ] {
                    do {
                        let invocation = try SONativeInvocation(text: source, name: "r4-liquid-refusal", limits: .default)
                        _ = try invocation.finishRetainingDiagnostics(mode: mode, extensionProfile: profile)
                        throw CheckFailure(message: "unproven multiline form published AST")
                    } catch SPFailure.unsupported { }
                    catch LiquidError.syntax { }
                    // A compatibility-projected numeric line is deliberately
                    // not accepted here: it would hide unproven precedence.
                    liquidRefusals += 1
                }
            }
        }
        let liquidCancellation = Task { () -> Bool in
            let source = "{% liquid\n raw\n echo hidden.v\n endraw\n echo value\n%}"
            do {
                let invocation = try SONativeInvocation(text: source, name: "r4-liquid-cancel", limits: .default,
                    checkpoint: { phase, count in
                        if phase == .framing && count >= 1 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                _ = try invocation.finish(mode: .strict2)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        try require(await liquidCancellation.value, "multiline owner cancellation did not propagate")
        try require(liquidOpaque == 12 && liquidNumeric == 6 &&
                    liquidRefusals == 30 && liquidBudget == 12, "R4 retained refusal population")
        print("w12br4-liquid-owner-controls-ok opaque=\(liquidOpaque) numeric=\(liquidNumeric) refusals=\(liquidRefusals) budget=\(liquidBudget) cancellation=1")
        // G1-C1/C2: measured closure targets and the three promoted R4
        // boundary controls. Keep the original root, work and cancellation
        // witnesses; the added opaque sequence never issues inner payloads.
        var c1Reserved = 0, c2Opaque = 0, c2Numeric = 0, c2Owners = 0, c2Budget = 0, c2Sequence = 0
        let c2Samples: [(source: String, expected: String, roots: [String], kind: String)] = [
            ("{% liquid\n doc\n echo hidden.v\n assign x = unused\n enddoc\n echo value\n%}", "V", ["value"], "doc"),
            ("{% liquid\n raw\n echo hidden.v\n echo value\n endraw\n echo value\n%}", "\n{{ hidden.v }}\n{{ value }}\nV", ["value"], "raw"),
            ("{% liquid\n assign x = value\n doc\n echo hidden.v\n enddoc\n echo x\n%}", "V", ["value", "x"], "doc"),
            ("{% liquid\n echo value\n raw\n echo hidden.v\n endraw\n echo value\n%}", "V\n{{ hidden.v }}\nV", ["value"], "raw"),
            ("{% liquid\n raw\n echo hidden.v\n endraw\n assign x = value\n echo x\n%}", "\n{{ hidden.v }}\nV", ["value", "x"], "raw"),
            ("{% liquid\n raw\n assign x = hidden.v\n endraw\n echo value\n%}", "\n{% assign x = hidden.v %}\nV", ["value"], "raw"),
            ("{% liquid\n echo value\n raw\n echo hidden.v\n endraw\n%}", "V\n{{ hidden.v }}\n", ["value"], "raw")
        ]
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for profile: LiquidExtensionProfile in [.standard, .closedSystemV1] {
                let reserved = "{% if value raw unused %}Y{% else %}N{% endif %}"
                let oldError: LiquidError
                do {
                    _ = try historicalTemplate(reserved, syntaxMode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "reserved operator admitted by comparator")
                } catch let error as LiquidError { oldError = error }
                do {
                    let invocation = try SONativeInvocation(text: reserved, name: "c1-reserved", limits: .default)
                    _ = try invocation.finish(mode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "reserved operator minted native AST")
                } catch let error as LiquidError {
                    guard case .syntax(let message, let line, let column) = error,
                          case .syntax(let expected, let oldLine, let oldColumn) = oldError else {
                        throw CheckFailure(message: "reserved operator did not reject at compile")
                    }
                    try require(message == "Unexpected token: raw" && line == 1 && column == 13 &&
                        message == expected && line == oldLine && column == oldColumn,
                        "reserved condition token projection")
                }
                c1Reserved += 1
                for sample in c2Samples {
                    let invocation = try SONativeInvocation(text: sample.source, name: "c2-opaque", limits: .default)
                    let result = try invocation.finish(mode: mode, extensionProfile: profile)
                    let old = try historicalTemplate(sample.source, syntaxMode: mode, extensionProfile: profile)
                    let trace = Trace()
                    let hosts = [LiquidHostObject("hidden", properties: [LiquidHostProperty("v") {
                        trace.hit("hidden"); return "H"
                    }])]
                    let context: LiquidObject = ["value": "V", "unused": "U"]
                    let engine = LiquidEngine()
                    let prior = try await engine.render(old, context: context, hostObjects: hosts)
                    let priorCalls = trace.take()
                    let output = try await engine.render(result.template, context: context, hostObjects: hosts)
                    let calls = trace.take()
                    let inspection = try engine.inspect(result.template)
                    let previousInspection = try engine.inspect(old)
                    try require(output == sample.expected && prior == output &&
                        calls.isEmpty && priorCalls.isEmpty &&
                        result.template.source.utf8.elementsEqual(sample.source.utf8) &&
                        inspection.variableRoots == sample.roots && inspection.variableRoots == previousInspection.variableRoots &&
                        inspection.filterNames.isEmpty && inspection.literalPartialNames.isEmpty && !inspection.hasDynamicPartials,
                        "extended protected liquid owner render/inspection/callback contract")
                    let tape = result.tape, buffer = tape.sourceBuffer
                    let protected = try (0..<tape.frameCount).filter { index in
                        try tape.event(at: index).protection == (sample.kind == "doc" ? .doc : .raw)
                    }
                    guard protected.count == 1, let index = protected.first else {
                        throw CheckFailure(message: "extended owner count")
                    }
                    let owner = try tape.event(at: index)
                    guard let parent = owner.parent else { throw CheckFailure(message: "extended liquid parent") }
                    let parentEvent = try tape.event(at: parent)
                    let children = try (0..<tape.frameCount).filter { try tape.event(at: $0).parent == index }
                    try require(parentEvent.role == .liquid && owner.payload == nil && children.isEmpty &&
                        owner.role == (sample.kind == "doc" ? .opaque : .raw) &&
                        buffer.value(owner.body).string.contains("hidden.v"), "extended protected frame custody")
                    do {
                        _ = try tape.ownedPayload(frame: index, source: buffer)
                        throw CheckFailure(message: "extended protected owner issued payload")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        _ = try tape.executablePayload(frame: index, source: buffer)
                        throw CheckFailure(message: "extended protected owner issued span")
                    } catch SPFailure.invalidOwnership { }
                    let exactWork = result.work.reduce(0, +)
                    let exact = try SONativeInvocation(text: sample.source, name: "c2-exact-work",
                        limits: .default, workCeiling: exactWork)
                    let exactResult = try exact.finish(mode: mode, extensionProfile: profile)
                    try require(exactResult.work == result.work, "extended owner exact work")
                    do {
                        let limited = try SONativeInvocation(text: sample.source, name: "c2-one-less",
                            limits: .default, workCeiling: exactWork - 1)
                        _ = try limited.finish(mode: mode, extensionProfile: profile)
                        throw CheckFailure(message: "extended owner published AST with insufficient work")
                    } catch LiquidError.limitExceeded("parseWork") { }
                    c2Owners += 1; c2Budget += 1; c2Opaque += 1
                }
                // Multiple protected owners share one bounded source plan,
                // including a real empty line in the first raw body.
                let sequence = "{% liquid\n raw\n echo hidden.v\n\n endraw\n doc\n assign x = unused\n enddoc\n raw\n assign x = hidden.v\n endraw\n echo value\n%}"
                let sequenceInvocation = try SONativeInvocation(text: sequence, name: "c2-multiple-owners", limits: .default)
                let sequenceResult = try sequenceInvocation.finish(mode: mode, extensionProfile: profile)
                let sequenceOld = try historicalTemplate(sequence, syntaxMode: mode, extensionProfile: profile)
                let sequenceEngine = LiquidEngine()
                let sequenceContext: LiquidObject = ["value": "V", "unused": "U", "hidden": ["v": "H"]]
                let sequenceOutput = try await sequenceEngine.render(sequenceResult.template, context: sequenceContext)
                let sequencePrevious = try await sequenceEngine.render(sequenceOld, context: sequenceContext)
                let sequenceInspection = try sequenceEngine.inspect(sequenceResult.template)
                try require(sequenceOutput == sequencePrevious &&
                    sequenceOutput == "\n{{ hidden.v }}\n\n\n{% assign x = hidden.v %}\nV" &&
                    sequenceInspection.variableRoots == ["value"] && sequenceInspection.filterNames.isEmpty,
                    "multiple protected owners literal sequence")
                let sequenceTape = sequenceResult.tape
                let sequenceOwners = try (0..<sequenceTape.frameCount).filter {
                    let event = try sequenceTape.event(at: $0)
                    return event.protection == .raw || event.protection == .doc
                }
                try require(sequenceOwners.count == 3, "multiple protected owners count")
                for index in sequenceOwners {
                    let children = try (0..<sequenceTape.frameCount).filter { try sequenceTape.event(at: $0).parent == index }
                    try require(children.isEmpty, "multiple protected owner minted child")
                    do {
                        _ = try sequenceTape.ownedPayload(frame: index, source: sequenceTape.sourceBuffer)
                        throw CheckFailure(message: "multiple protected owner issued payload")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        _ = try sequenceTape.executablePayload(frame: index, source: sequenceTape.sourceBuffer)
                        throw CheckFailure(message: "multiple protected owner issued span")
                    } catch SPFailure.invalidOwnership { }
                }
                c2Sequence += 1
                for prefixStatement in ["assign x = value", "echo value"] {
                    let prefix = "é{% liquid\n " + prefixStatement + "\n "
                    let source = prefix + "7\n echo value\n%}TAIL"
                    let identity = DiagnosticSourceIdentity.partial(ScalarKey("e\u{301}"))
                    let legacyError: LiquidError
                    do {
                        _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile)
                        throw CheckFailure(message: "numeric continuation unexpectedly admitted by legacy")
                    } catch let error as LiquidError { legacyError = error }
                    let admission = try SONativeSourceAdmission.admit(source, limit: LiquidLimits.default.sourceBytes)
                    var work = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
                    let tape = try SOFrameTape.nativeFraming(admission: admission, name: "c2-numeric-tape",
                        diagnosticIdentity: identity, limits: .default, budget: &work)
                    let rejected = try (0..<tape.frameCount).filter { try tape.event(at: $0).protection == .inertTag }
                    guard rejected.count == 1, let index = rejected.first else {
                        throw CheckFailure(message: "numeric continuation lacks inert rejection part")
                    }
                    let event = try tape.event(at: index)
                    try require(event.role == .statement && event.payload == nil &&
                        tape.sourceBuffer.value(event.body).string.trimmingCharacters(in: .whitespaces) == "7",
                        "numeric continuation original source")
                    do {
                        _ = try tape.ownedPayload(frame: index, source: tape.sourceBuffer)
                        throw CheckFailure(message: "numeric rejection issued payload")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        _ = try tape.executablePayload(frame: index, source: tape.sourceBuffer)
                        throw CheckFailure(message: "numeric rejection issued span")
                    } catch SPFailure.invalidOwnership { }
                    do {
                        let invocation = try SONativeInvocation(text: source, name: "c2-numeric",
                            diagnosticIdentity: identity, limits: .default)
                        _ = try invocation.finishRetainingDiagnostics(mode: mode, extensionProfile: profile)
                        throw CheckFailure(message: "numeric continuation published AST")
                    } catch let diagnostic as SONativeDiagnostic {
                        guard case .liquidLineUnexpectedNumber(let value, let offset, let projectedLine) = diagnostic.reason,
                              let error = diagnostic.projected() as? LiquidError,
                              case .syntax(let message, let line, let column) = error,
                              case .syntax(let expected, let oldLine, let oldColumn) = legacyError else {
                            throw CheckFailure(message: "numeric continuation lost typed rejection")
                        }
                        try require(diagnostic.sourceIdentity == identity && value == 7 &&
                            offset == prefix.utf8.count && projectedLine == 2 &&
                            line == 2 && column == 4 && message == expected &&
                            line == oldLine && column == oldColumn,
                            "numeric continuation legacy presentation vs original offset")
                    }
                    c2Numeric += 1
                }
            }
        }
        let c2Cancellation = Task { () -> Bool in
            let source = "{% liquid\n raw\n" + String(repeating: " echo hidden.v\n", count: 256) + " endraw\n echo value\n%}"
            do {
                let invocation = try SONativeInvocation(text: source, name: "c2-cancel",
                    limits: .default, checkpoint: { phase, count in
                        if phase == .framing && count >= 512 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                _ = try invocation.finish(mode: .lax)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        try require(await c2Cancellation.value, "extended opaque cancellation")
        try require(c1Reserved == 6 && c2Opaque == 42 && c2Numeric == 12 &&
                    c2Owners == 42 && c2Budget == 42 && c2Sequence == 6, "C1/C2 control population")
        print("g1-c1c2-owner-controls-ok reserved=\(c1Reserved) opaque=\(c2Opaque) numeric=\(c2Numeric) owner=\(c2Owners) budget=\(c2Budget) sequence=\(c2Sequence) cancellation=1")
        // W1.2B-R5: prove terminal diagnostic extents without granting
        // nested payload authority; only a native conditional leading dash
        // can discharge the unmatched quote using its full inert span.
        var r5Comparisons = 0, r5Mapped = 0, r5Unmapped = 0, r5Owners = 0
        var r5Refusals = 0, r5Budget = 0
        let r5Samples: [(source: String, kind: String)] = [
            ("{{ 'x' | append:'y'\" | {{ hidden }}\" | upcase }}", "brace"),
            ("{{ - 'x|y' }}TAIL", "pipe"),
            ("{{ - 'unfinished }}", "dash")
        ]
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for profile: LiquidExtensionProfile in [.standard, .closedSystemV1] {
                for sample in r5Samples {
                    let context: LiquidObject = ["-": "D", "hidden": "H"]
                    let oldError: LiquidError?
                    let oldOutput: String?
                    do {
                        let old = try historicalTemplate(sample.source, syntaxMode: mode, extensionProfile: profile)
                        oldOutput = try await LiquidEngine().render(old, context: context)
                        oldError = nil
                    } catch let error as LiquidError {
                        oldOutput = nil
                        oldError = error
                    }
                    do {
                        let invocation = try SONativeInvocation(text: sample.source, name: "r5-parity",
                            limits: .default)
                        let result = try invocation.finish(mode: mode, extensionProfile: profile)
                        let output = try await LiquidEngine().render(result.template, context: context)
                        let inspection = try LiquidEngine().inspect(result.template)
                        try require(sample.kind == "dash" && mode == .lax && oldError == nil &&
                                    oldOutput == "D" && output == oldOutput &&
                                    inspection.variableRoots == ["-"] && inspection.filterNames.isEmpty &&
                                    inspection.literalPartialNames.isEmpty && !inspection.hasDynamicPartials &&
                                    result.recoveries.count == 1 &&
                                    result.recoveries[0].diagnostic == "Interpreted leading lax dash root" &&
                                    result.recoveries[0].span.range == (3..<17),
                                    "R5 native/legacy dash outcome or inert witness differs")
                    } catch let error as LiquidError {
                        guard let oldError,
                              case .syntax(let message, let line, let column) = error,
                              case .syntax(let oldMessage, let oldLine, let oldColumn) = oldError else {
                            throw CheckFailure(message: "R5 unexpected rejection")
                        }
                        try require(message == oldMessage && line == oldLine && column == oldColumn,
                                    "R5 exact public rejection differs")
                    }
                    r5Comparisons += 1
                }
            }
        }
        for profile: LiquidExtensionProfile in [.standard, .closedSystemV1] {
            let prefix = "é\n"
            let outer = "{{ 'x' | append:'y'\" | "
            let source = prefix + outer + "{{ hidden }}\" | upcase }}"
            let identity = DiagnosticSourceIdentity.partial(ScalarKey("e\u{301}"))
            // The quote-aware tape still has the full outer output owner.
            // Its nested braces are inside a protected quote, never a
            // separately executable output or a synthetic raw-close frame.
            let braceAdmission = try SONativeSourceAdmission.admit(source, limit: LiquidLimits.default.sourceBytes)
            var braceBudget = SPBudget(bytes: braceAdmission.byteCount, ceiling: nil, checkpoint: nil)
            let braceTape = try SOFrameTape.nativeFraming(admission: braceAdmission, name: "r5-brace-frame",
                diagnosticIdentity: identity, limits: .default, budget: &braceBudget)
            try require(braceTape.partCount == 2, "nested braces created executable part")
            let outerPart = try braceTape.part(at: 1)
            let outerEvent = try braceTape.event(at: outerPart.frame)
            try require(outerEvent.role == .output && outerEvent.complete.upperBound == source.utf8.count,
                        "raw diagnostic close replaced actual output close")
            let braceOffset = (prefix + outer).utf8.count
            let protected = try (0..<braceTape.frameCount).filter { index in
                let event = try braceTape.event(at: index)
                return event.protection == .quoted && event.body.contains(braceOffset)
            }
            guard protected.count == 1, let quoteIndex = protected.first else {
                throw CheckFailure(message: "nested braces lost quote ownership")
            }
            let quoteEvent = try braceTape.event(at: quoteIndex)
            try require(quoteEvent.parent == outerPart.frame && quoteEvent.payload == nil,
                        "paired quote child was not protected")
            do {
                _ = try braceTape.ownedPayload(frame: quoteIndex, source: braceTape.sourceBuffer)
                throw CheckFailure(message: "paired quote child published owned payload")
            } catch SPFailure.invalidOwnership { }
            do {
                _ = try braceTape.executablePayload(frame: quoteIndex, source: braceTape.sourceBuffer)
                throw CheckFailure(message: "paired quote child published raw span")
            } catch SPFailure.invalidOwnership { }
            do {
                let invocation = try SONativeInvocation(text: source, name: "r5-brace-origin",
                    diagnosticIdentity: identity, limits: .default)
                _ = try invocation.finishRetainingDiagnostics(mode: .lax, extensionProfile: profile)
                throw CheckFailure(message: "nested brace fragment published AST")
            } catch let diagnostic as SONativeDiagnostic {
                let offset = (prefix + outer).utf8.count
                let close = offset + "{{ hidden ".utf8.count
                guard case .lexical(.unexpectedCharacter("{", let actual, .resolved(let origin)?)) = diagnostic.reason else {
                    throw CheckFailure(message: "R5 nested brace did not retain actual typed origin")
                }
                try require(actual == offset && diagnostic.sourceIdentity == identity &&
                    origin.sourceIdentity == identity && origin.construct == (prefix.utf8.count..<(close + 2)) &&
                    origin.markup == ((prefix.utf8.count + 2)..<close) &&
                    origin.offending == offset..<(offset + 1) &&
                    origin.anchor == prefix.utf8.count &&
                    origin.position == DiagnosticSourcePosition(line: 2, column: 1) &&
                    origin.contextText.utf8.elementsEqual((outer.dropFirst(2) + "{{ hidden ").utf8),
                    "R5 raw diagnostic extent vs native owner custody")
                r5Mapped += 1
            }
            let pipeSource = prefix + "{{ - 'x|y' }}TAIL"
            do {
                let invocation = try SONativeInvocation(text: pipeSource, name: "r5-pipe-origin",
                    diagnosticIdentity: identity, limits: .default)
                _ = try invocation.finishRetainingDiagnostics(mode: .lax, extensionProfile: profile)
                throw CheckFailure(message: "quoted-pipe tail published AST")
            } catch let diagnostic as SONativeDiagnostic {
                guard case .lexical(.unterminatedString(let offset)) = diagnostic.reason,
                      let error = diagnostic.projected() as? LiquidError,
                      case .syntax(let message, nil, nil) = error else {
                    throw CheckFailure(message: "R5 pipe lost typed unmapped rejection")
                }
                try require(diagnostic.sourceIdentity == identity &&
                    offset == (prefix + "{{ - 'x|y").utf8.count && message == "Unterminated string literal",
                    "R5 actual second quote offset")
                r5Unmapped += 1
            }
            let dashSource = prefix + "{{ - \"hidden2 }}"
            let admission = try SONativeSourceAdmission.admit(dashSource, limit: LiquidLimits.default.sourceBytes)
            var local = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
            let tape = try SOFrameTape.nativeFraming(admission: admission, name: "r5-conditional-dash",
                diagnosticIdentity: identity, limits: .default, budget: &local)
            try require(tape.partCount == 2 && tape.frameCount == 2, "R5 conditional dash minted extra child")
            let part = try tape.part(at: 1)
            let buffer = tape.sourceBuffer
            let payload = try tape.ownedPayload(frame: part.frame, source: buffer)
            do {
                _ = try tape.executablePayload(frame: part.frame, source: buffer)
                throw CheckFailure(message: "conditional dash exposed raw executable span")
            } catch SPFailure.invalidOwnership { }
            do {
                _ = try payload.child(payload.range, source: buffer)
                throw CheckFailure(message: "conditional dash exposed child payload")
            } catch SPFailure.invalidOwnership { }
            do {
                _ = try SOExpressionReader(source: buffer, payload: payload, mode: .lax,
                    extensionProfile: profile, depthLimit: 64, budget: local)
                throw CheckFailure(message: "conditional dash entered generic grammar")
            } catch SPFailure.invalidOwnership { }
            var reader = try SOExpressionReader(source: buffer, payload: payload, mode: .lax,
                extensionProfile: profile, depthLimit: 64, budget: local,
                completeOutput: true, ownedLexicalDiagnostics: true)
            do {
                _ = try reader.headerPeek()
                throw CheckFailure(message: "conditional dash entered header grammar")
            } catch SPFailure.invalidOwnership { }
            let outcome = try reader.expression(allowEmpty: true)
            guard case .recovered(let expression, let witnesses) = outcome,
                  case .variable(let root) = expression, root.string == "-",
                  witnesses.count == 1, witnesses[0].span.range ==
                    ((prefix + "{{ ").utf8.count..<(dashSource.utf8.count - 2)),
                  reader.conditionalGrant == nil else {
                throw CheckFailure(message: "conditional dash wrong discharge or later grant")
            }
            for mode: LiquidSyntaxMode in [.strict, .strict2] {
                var strict = try SOExpressionReader(source: buffer, payload: payload, mode: mode,
                    extensionProfile: profile, depthLimit: 64, budget: local,
                    completeOutput: true, ownedLexicalDiagnostics: true)
                do {
                    let result = try strict.expression(allowEmpty: true)
                    guard case .rejected = result else {
                        throw CheckFailure(message: "strict conditional dash admitted")
                    }
                } catch is LexerError { }
                try require(strict.conditionalGrant == nil, "strict conditional dash issued grant")
            }
            r5Owners += 1
            let invocation = try SONativeInvocation(text: dashSource, name: "r5-work", limits: .default)
            let parsed = try invocation.finish(mode: .lax, extensionProfile: profile)
            let expectedWork = parsed.work.reduce(0, +)
            let exact = try SONativeInvocation(text: dashSource, name: "r5-work-exact",
                limits: .default, workCeiling: expectedWork)
            let replay = try exact.finish(mode: .lax, extensionProfile: profile)
            let output = try await LiquidEngine().render(replay.template, context: ["-": "D"])
            try require(output == prefix + "D" && replay.work == parsed.work, "conditional dash exact budget")
            do {
                let insufficient = try SONativeInvocation(text: dashSource, name: "r5-work-less",
                    limits: .default, workCeiling: expectedWork - 1)
                _ = try insufficient.finish(mode: .lax, extensionProfile: profile)
                throw CheckFailure(message: "conditional dash one-less budget published AST")
            } catch LiquidError.limitExceeded("parseWork") { }
            r5Budget += 1
            // The former three proof-boundary refusals are now positive
            // compatibility cases. Compare all modes and profiles, rather
            // than merely removing the old negative assertions.
            for sample in [
                ("{{ - 'unfinished }}TAIL", "DTAIL"),
                ("{{ - 'unfinished.v }}", "D"),
                ("{{ value }}{{ - 'unfinished }}", "VD")
            ] {
                let context: LiquidObject = ["-": "D", "value": "V"]
                for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
                    let old: Result<String, LiquidError>
                    do {
                        let template = try historicalTemplate(sample.0, syntaxMode: mode, extensionProfile: profile)
                        old = .success(try await LiquidEngine().render(template, context: context))
                    } catch let error as LiquidError { old = .failure(error) }
                    do {
                        let invocation = try SONativeInvocation(text: sample.0, name: "c3-dash-continuation", limits: .default)
                        let result = try invocation.finish(mode: mode, extensionProfile: profile)
                        let output = try await LiquidEngine().render(result.template, context: context)
                        try require(mode == .lax && output == sample.1 && (try? old.get()) == output &&
                            result.recoveries.count == 1, "dash continuation compatibility")
                    } catch let error as LiquidError {
                        guard case .failure(let expected) = old,
                              case .syntax(let message, let line, let column) = error,
                              case .syntax(let oldMessage, let oldLine, let oldColumn) = expected else {
                            throw CheckFailure(message: "dash continuation wrong rejection")
                        }
                        try require(message == oldMessage && line == oldLine && column == oldColumn,
                                    "dash continuation exact rejection")
                    }
                    r5Comparisons += 1
                }
            }
            // The same exact owner-bound grant must guard *both* later
            // output frames. A strict reader must never issue a grant.
            let continuation = "{{ 'abc' | append:'x'\" }}{{ hidden.v }}{{ value }}"
            let continuationAdmission = try SONativeSourceAdmission.admit(continuation, limit: LiquidLimits.default.sourceBytes)
            var work = SPBudget(bytes: continuationAdmission.byteCount, ceiling: nil, checkpoint: nil)
            let continuationTape = try SOFrameTape.nativeFraming(admission: continuationAdmission, name: "c3-multiple-continuation",
                limits: .default, budget: &work)
            try require(continuationTape.partCount == 3, "conditional continuation part count")
            let first = try continuationTape.part(at: 0)
            let firstPayload = try continuationTape.ownedPayload(frame: first.frame, source: continuationTape.sourceBuffer)
            for index in 1..<3 {
                let later = try continuationTape.part(at: index)
                try require(later.role == .output, "conditional continuation role")
                do {
                    _ = try continuationTape.ownedPayload(frame: later.frame, source: continuationTape.sourceBuffer)
                    throw CheckFailure(message: "undischarged later output issued payload")
                } catch SPFailure.invalidOwnership { }
                do {
                    _ = try continuationTape.executablePayload(frame: later.frame, source: continuationTape.sourceBuffer)
                    throw CheckFailure(message: "undischarged later output issued span")
                } catch SPFailure.invalidOwnership { }
            }
            var continuationReader = try SOExpressionReader(source: continuationTape.sourceBuffer,
                payload: firstPayload, mode: .lax, extensionProfile: profile,
                depthLimit: 64, budget: work, completeOutput: true, ownedLexicalDiagnostics: true)
            guard case .recovered = try continuationReader.expression(allowEmpty: true),
                  let grant = continuationReader.conditionalGrant else {
                throw CheckFailure(message: "conditional continuation not discharged")
            }
            for index in 1..<3 {
                let later = try continuationTape.part(at: index)
                _ = try continuationTape.ownedPayload(frame: later.frame, source: continuationTape.sourceBuffer,
                                                       conditionalGrant: grant)
            }
            for mode: LiquidSyntaxMode in [.strict, .strict2] {
                var strict = try SOExpressionReader(source: continuationTape.sourceBuffer,
                    payload: firstPayload, mode: mode, extensionProfile: profile,
                    depthLimit: 64, budget: work, completeOutput: true, ownedLexicalDiagnostics: true)
                do {
                    let result = try strict.expression(allowEmpty: true)
                    guard case .rejected = result else { throw CheckFailure(message: "strict continuation admitted") }
                } catch is LexerError { }
                try require(strict.conditionalGrant == nil, "strict continuation issued grant")
            }
            for source in [
                "{{ 'x' | append:'y'\" | {{ hidden.v }}\" | upcase }}",
                "{{ - 'x|y' }}TAIL'",
                "{{ - 'x|y' }}{{ hidden }}",
                "{{ - 'unfinished|suffix }}",
                "{{ 'unfinished }}"
            ] {
                do {
                    let invocation = try SONativeInvocation(text: source, name: "r5-unproven", limits: .default)
                    _ = try invocation.finish(mode: .lax, extensionProfile: profile)
                    throw CheckFailure(message: "R5 unproven neighbor published AST")
                } catch SPFailure.unsupported { }
                catch LiquidError.syntax { }
                r5Refusals += 1
            }
        }
        let r5Cancellation = Task { () -> Bool in
            let source = "{{ - '" + String(repeating: "a", count: 8192) + " }}"
            do {
                let invocation = try SONativeInvocation(text: source, name: "r5-cancel",
                    limits: .default, checkpoint: { phase, count in
                        if phase == .framing && count >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                    })
                _ = try invocation.finish(mode: .lax)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        try require(await r5Cancellation.value, "R5 conditional dash cancellation")
        try require(r5Comparisons == 36 && r5Mapped == 2 && r5Unmapped == 2 &&
            r5Owners == 2 && r5Refusals == 10 && r5Budget == 2, "R5 lexical owner population")
        print("w12br5-lexical-owner-controls-ok comparison=\(r5Comparisons) mapped=\(r5Mapped) unmapped=\(r5Unmapped) owner=\(r5Owners) refusals=\(r5Refusals) budget=\(r5Budget) cancellation=1")
        for count in [128, 256, 512, 1024, 4096] {
            let template = "{% comment %}" + String(repeating: "{{}}", count: count) + "{% endcomment %}"
            let invocation = try SONativeInvocation(text: template, name: "native-dense", limits: .default)
            let parsed = try invocation.finish(mode: .strict2)
            let output = try await LiquidEngine().render(parsed.template)
            try require(output.isEmpty && parsed.work.reduce(0, +) <= template.utf8.count * 32 + 4096, "native dense work")
            if count == 1024 { try require(template.utf8.count == 4125, "historical dense identity") }
            print("native-dense count=\(count) bytes=\(template.utf8.count) work=\(parsed.work) frames=\(parsed.tape.frameCount)")
        }
        let nativeCancelled = Task { () -> Bool in
            let source = "{% comment %}" + String(repeating: "{{}}", count: 4096) + "{% endcomment %}"
            do {
                let invocation = try SONativeInvocation(text: source, name: "cancelled-native", limits: .default, checkpoint: { phase, count in
                    if phase == .markers && count >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                })
                _ = try invocation.finish(mode: .strict2)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        try require(await nativeCancelled.value, "native comment scan cancellation")
        let nativeLimited = "{% comment %}" + String(repeating: "{{}}", count: 128) + "{% endcomment %}"
        do { let invocation = try SONativeInvocation(text: nativeLimited, name: "limited-native", limits: .default, workCeiling: nativeLimited.utf8.count + 8); _ = try invocation.finish(mode: .lax); throw CheckFailure(message: "native exhaustion published AST") }
        catch LiquidError.limitExceeded(let name) { try require(name == "parseWork", "native exhaustion identity") }
        let protectedSource = "{% comment %}{% comment %}x{% endcomment %}{% raw %}r{% endraw %}{% echo 'q' %}{% endcomment %}{{ 'z' }}"
        var protectedBudget = SPBudget(bytes: protectedSource.utf8.count, ceiling: nil, checkpoint: nil)
        let protectedAdmission = try SONativeSourceAdmission.admit(protectedSource, limit: LiquidLimits.default.sourceBytes)
        let protectedTape = try SOFrameTape.nativeFraming(admission: protectedAdmission, name: "protected", limits: .default, budget: &protectedBudget)
        let protectedBuffer = protectedTape.sourceBuffer
        let roles = try (0..<protectedTape.frameCount).map { try protectedTape.event(at: $0).role }
        try require(roles.contains(.nestedComment) && roles.contains(.nestedRaw) && roles.contains(.inertTag) && roles.contains(.quoted), "protected child roles")
        let protectedKinds = try (0..<protectedTape.frameCount).map { try protectedTape.event(at: $0).protection }
        try require(protectedKinds.contains(.comment) && protectedKinds.contains(.raw) && protectedKinds.contains(.inertTag) && protectedKinds.contains(.quoted), "protected child classifications")
        for index in 0..<protectedTape.frameCount {
            let event = try protectedTape.event(at: index)
            if [.nestedComment, .nestedRaw, .inertTag, .quoted].contains(event.role) {
                do { _ = try protectedTape.ownedPayload(frame: index, source: protectedBuffer); throw CheckFailure(message: "protected child promoted") }
                catch SPFailure.invalidOwnership { }
            }
        }
        // D1B-tag: exact retained elseif/else_if token identities and
        // bounded plain unknown-tag rejection. Test the public retained
        // parser as the oracle, never the older experimental frame adapter.
        // Counts below are subobservations of this separate FrameTape gate.
        var aliasAcceptances = 0
        var aliasOwnerRejections = 0
        var plainTagRejections = 0
        let profiles: [LiquidExtensionProfile] = [.standard, .closedSystemV1]
        func syntaxFailure(_ operation: () throws -> Void) throws -> (String, Int?, Int?) {
            do {
                try operation()
                throw CheckFailure(message: "Invalid tag published AST")
            } catch LiquidError.syntax(let message, let line, let column) {
                return (message, line, column)
            }
        }
        let tagEngine = LiquidEngine()
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for profile in profiles {
                for alias in ["elseif", "else_if"] {
                    let vectors: [(String, String)] = [
                        ("{% if false %}A{% \(alias) true %}B{% else %}C{% endif %}", "B"),
                        ("{% unless true %}A{% \(alias) true %}B{% else %}C{% endunless %}", "B"),
                        ("{% liquid\nif false\necho 'A'\n\(alias) true\necho 'B'\nelse\necho 'C'\nendif\n%}", "B"),
                        ("{% capture c %}{% if false %}A{% \(alias) true %}B{% endif %}{% endcapture %}{{ c }}", "B"),
                        ("{% comment %}{% \(alias) true %}{% endcomment %}{{ 'V' }}", "V"),
                        ("{% raw %}{% \(alias) true %}{% endraw %}", "{% \(alias) true %}")
                    ]
                    for (source, output) in vectors {
                        let previous = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile)
                        let invocation = try SONativeInvocation(text: source, name: "alias-owner", limits: .default)
                        let current = try invocation.finish(mode: mode, extensionProfile: profile)
                        try require(current.template.source.utf8.elementsEqual(source.utf8) &&
                                    current.template.syntaxMode == mode && current.template.extensionProfile == profile,
                                    "Alias source or policy changed")
                        try require(try tagEngine.inspect(previous) == tagEngine.inspect(current.template),
                                    "Alias inspection differs")
                        let a = try await tagEngine.renderWithDiagnostics(previous)
                        let b = try await tagEngine.renderWithDiagnostics(current.template)
                        let c = try await tagEngine.render(current.template)
                        try require(a.output == output && b.output == a.output && c == a.output &&
                                    a.diagnostics.isEmpty && b.diagnostics.isEmpty && current.recoveries.isEmpty,
                                    "Alias output or diagnostic differs")
                        aliasAcceptances += 1
                    }
                    // A spelling alias cannot introduce branch authority in
                    // a case, loop, root, or another liquid owner.
                    for source in [
                        "{% \(alias) true %}",
                        "{% case x %}{% \(alias) true %}{% endcase %}",
                        "{% for x in y %}{% \(alias) true %}{% endfor %}",
                        "{% if true %}{% liquid\n\(alias) true\necho 'X'\n%}{% endif %}"
                    ] {
                        _ = try syntaxFailure { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        _ = try syntaxFailure {
                            let invocation = try SONativeInvocation(text: source, name: "alias-refusal", limits: .default)
                            _ = try invocation.finish(mode: mode, extensionProfile: profile)
                        }
                        aliasOwnerRejections += 1
                    }
                }
                // Seven storefront extensions remain excluded. Three
                // ordinary unknown names cover ASCII, hyphen and UTF-8.
                for name in ["form", "paginate", "section", "schema", "layout", "javascript", "stylesheet",
                             "unregistered", "some-unknown", "café"] {
                    for source in ["A{%- \(name) -%}B", "{% liquid\n  \(name)\n%}"] {
                        let a = try syntaxFailure { _ = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile) }
                        let b = try syntaxFailure {
                            let invocation = try SONativeInvocation(text: source, name: "plain-unknown", limits: .default)
                            _ = try invocation.finish(mode: mode, extensionProfile: profile)
                        }
                        let expected = "Unknown tag '\(name)'"
                        try require(a.0 == expected && b.0 == a.0 &&
                                    a.1 == nil && a.2 == nil && b.1 == a.1 && b.2 == a.2,
                                    "Plain unknown-tag reason/location differs")
                        plainTagRejections += 1
                    }
                }
            }
        }
        try require(aliasAcceptances == 72 && aliasOwnerRejections == 48 &&
                    plainTagRejections == 120, "D1B tag-boundary inventory changed")
        print("d1b-tag-boundaries-ok alias-acceptance=\(aliasAcceptances) owner-rejection=\(aliasOwnerRejections) plain-tag-rejection=\(plainTagRejections)")
        print("frame-tape-controls-ok size=\(MemoryLayout<SOFrameEvent>.size) stride=\(MemoryLayout<SOFrameEvent>.stride) alignment=\(MemoryLayout<SOFrameEvent>.alignment)")
    }
}
