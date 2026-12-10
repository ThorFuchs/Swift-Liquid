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
        let input = "A{{- 'x' -}} B{% comment %}{{ hidden.v }}{% endcomment %}"
        var budget = SPBudget(bytes: input.utf8.count, ceiling: nil, checkpoint: nil)
        let source = try SPSourceBuffer(input, name: "root", budget: &budget)
        let tape = try SOFrameTape.experimentalFraming(source: source, maxDepth: 128, budget: &budget)
        try require(tape.partCount == 4, "part count")
        let text = try tape.part(at: 0)
        let output = try tape.part(at: 1)
        let tail = try tape.part(at: 2)
        let comment = try tape.part(at: 3)
        try require(text.role == .text && output.role == .output && tail.role == .text && comment.role == .opaque, "part roles")
        let outputEvent = try tape.event(at: output.frame)
        try require(outputEvent.role == .output && outputEvent.leftTrim && outputEvent.rightTrim, "event role and lexical flags")
        let owned = try tape.ownedPayload(frame: output.frame, source: source)
        var reader = try SOExpressionReader(source: source, payload: owned, mode: .lax, depthLimit: 128, budget: budget)
        guard case .success = try reader.expression() else { throw CheckFailure(message: "owned expression did not parse") }
        do { _ = try owned.child(0..<source.bytes.count, source: source); throw CheckFailure(message: "unbounded child accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try tape.ownedPayload(frame: comment.frame, source: source); throw CheckFailure(message: "protected region issued grammar authority") }
        catch SPFailure.invalidOwnership { }
        let outputPayload = try tape.executablePayload(frame: output.frame, source: source)
        try require(source.value(outputPayload.range).string == " 'x' ", "owned output payload")
        try require(try tape.effectiveText(part: tail, source: source).map { source.value($0.range).string } == "B", "effective text")
        do { _ = try tape.executablePayload(frame: comment.frame, source: source); throw CheckFailure(message: "comment issued executable payload") }
        catch SPFailure.invalidOwnership { }
        var otherBudget = SPBudget(bytes: input.utf8.count, ceiling: nil, checkpoint: nil)
        let otherSource = try SPSourceBuffer(input, name: "root", budget: &otherBudget)
        do { _ = try tape.executablePayload(frame: output.frame, source: otherSource); throw CheckFailure(message: "cross-source span accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try SOExpressionReader(source: otherSource, payload: owned, mode: .lax, depthLimit: 128, budget: otherBudget); throw CheckFailure(message: "cross-source grammar accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try tape.part(at: 999); throw CheckFailure(message: "out-of-range part accepted") }
        catch SPFailure.invalidOwnership { }
        let malformed = "{{ 'unfinished }}"
        var malformedBudget = SPBudget(bytes: malformed.utf8.count, ceiling: nil, checkpoint: nil)
        let malformedSource = try SPSourceBuffer(malformed, name: "bad", budget: &malformedBudget)
        do { _ = try SOFrameTape.experimentalFraming(source: malformedSource, maxDepth: 128, budget: &malformedBudget); throw CheckFailure(message: "malformed source produced tape") }
        catch SPFailure.syntax { }
        var secondBudget = SPBudget(bytes: input.utf8.count, ceiling: nil, checkpoint: nil)
        let secondTape = try SOFrameTape.experimentalFraming(source: source, maxDepth: 128, budget: &secondBudget)
        do { _ = try secondTape.effectiveText(part: tail, source: source); throw CheckFailure(message: "cross-tape part accepted") }
        catch SPFailure.invalidOwnership { }
        var exhausted = SPBudget(bytes: input.utf8.count, ceiling: 1, checkpoint: nil)
        do { _ = try SOFrameTape.experimentalFraming(source: source, maxDepth: 128, budget: &exhausted); throw CheckFailure(message: "exhaustion produced tape") }
        catch LiquidError.limitExceeded(let name) { try require(name == "parseWork", "wrong exhaustion") }
        let coordinates = "é\r\nα\rZ\nQ"
        var coordinateBudget = SPBudget(bytes: coordinates.utf8.count, ceiling: nil, checkpoint: nil)
        let coordinateSource = try SPSourceBuffer(coordinates, name: "coordinates", budget: &coordinateBudget)
        let coordinateTape = try SOFrameTape.experimentalFraming(source: coordinateSource, maxDepth: 128, budget: &coordinateBudget)
        let point = try coordinateTape.coordinates(at: 6, source: coordinateSource)
        try require(point.line == 2 && point.column == 2, "scalar coordinates")
        do { _ = try coordinateTape.coordinates(at: 1, source: coordinateSource); throw CheckFailure(message: "non-scalar coordinate") }
        catch SPFailure.invalidOwnership { }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for template in ["plain", "A{{ 'x' }}B", "{% if true %}yes{% else %}no{% endif %}",
                             "{% unless true %}no{% elsif true %}yes{% endunless %}",
                             "A{% raw %}{{ hidden.v }}{% endraw %}B",
                             "A{% comment %}{{ hidden.v }}{% endcomment %}B",
                             "{% liquid\n assign x = 'ok'\n echo x\n %}"] {
                var baseline = try SPParser(template, mode: mode)
                let expected = try baseline.parse()
                var candidate = try SPParser(template, mode: mode)
                let actual = try candidate.parseDirect()
                let engine = LiquidEngine()
                let a = try await engine.renderWithDiagnostics(expected.template)
                let b = try await engine.renderWithDiagnostics(actual.template)
                try require(a.output == b.output && a.diagnostics.map(\.message) == b.diagnostics.map(\.message), "direct assembler semantics")
                let ai = try engine.inspect(expected.template); let bi = try engine.inspect(actual.template)
                try require(ai == bi, "direct assembler inspection")
                let ad = try engine.inspectDependencies(expected.template, templates: [:]); let bd = try engine.inspectDependencies(actual.template, templates: [:])
                try require(ad.edges.count == bd.edges.count, "direct assembler dependencies")
            }
        }
        for text in ["", "plain ASCII", "é\r\nα\rZ\nQ", String(repeating: "e\u{0301}", count: 300)] {
            var fusedBudget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let fused = try SOFrameTape.fusedTextOnly(text: text, name: "fused", limits: .default, budget: &fusedBudget)
            let fusedSource = fused.sourceBuffer
            try require(fusedSource.text.utf8.elementsEqual(text.utf8) && fusedSource.bytes == Array(text.utf8), "fused byte conservation")
            var legacyBudget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let legacy = try SPSourceBuffer(text, name: "legacy", budget: &legacyBudget)
            for i in 0...text.utf8.count where legacy.span(i, i) != nil {
                let a = try fused.coordinates(at: i, source: fusedSource)
                try require(a.line == legacy.line(at: i) && a.column == legacy.column(at: i), "fused coordinates")
            }
            try require(fused.partCount == (text.isEmpty ? 0 : 1), "fused text part count")
            let invocation = try SOFusedInvocation(text: text, name: "fused-invocation", limits: .default)
            let result = try invocation.finish(mode: .lax)
            let rendered = try await LiquidEngine().render(result.template)
            try require(rendered.utf8.elementsEqual(text.utf8), "fused/direct text output")
        }
        for text in [String(repeating: "a", count: 65536), String(repeating: "{x", count: 32768)] {
            var measured = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: nil)
            let scan = try SOFusedTextScanner.scan(text, name: "counted", limits: .default, budget: &measured)
            try require(scan.admissionBytes == text.utf8.count && scan.scannedBytes == text.utf8.count, "fused scan accounting")
            try require(scan.markerLookaheads == (text.first == "{" ? 32768 : 0), "marker lookahead accounting")
            try require(measured.work[SPPhase.source.rawValue] == text.utf8.count && measured.work[SPPhase.framing.rawValue] == text.utf8.count, "logical work accounting")
        }
        let cancelled = Task { () -> Bool in
            let text = String(repeating: "a", count: 65536)
            var budget = SPBudget(bytes: text.utf8.count, ceiling: nil, checkpoint: { phase, count in
                if phase == .framing && count >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
            })
            do { _ = try SOFrameTape.fusedTextOnly(text: text, name: "cancelled", limits: .default, budget: &budget); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        try require(await cancelled.value, "fused mid-scan cancellation")
        var limitedProfile = LiquidLimits.default
        limitedProfile.sourceBytes = 4
        var precedenceBudget = SPBudget(bytes: 8, ceiling: 1, checkpoint: nil)
        do { _ = try SOFrameTape.fusedTextOnly(text: "12345678", name: "precedence", limits: limitedProfile, budget: &precedenceBudget); throw CheckFailure(message: "source limit accepted") }
        catch LiquidError.limitExceeded(let name) { try require(name == "sourceBytes", "source limit lost precedence") }
        let cancelledBeforeAdmission = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { let invocation = try SOFusedInvocation(text: "text", name: "cancelled", limits: .default); _ = try invocation.finish(mode: .lax); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        try require(await cancelledBeforeAdmission.value, "invocation cancellation before admission")
        do { let invocation = try SOFusedInvocation(text: "long text", name: "limited", limits: .default, workCeiling: 1); _ = try invocation.finish(mode: .lax); throw CheckFailure(message: "exhausted invocation returned AST") }
        catch LiquidError.limitExceeded(let name) { try require(name == "parseWork", "wrong invocation exhaustion") }
        let markupForFused = "before {{ value }} after"
        var unsupportedBudget = SPBudget(bytes: markupForFused.utf8.count, ceiling: nil, checkpoint: nil)
        do { _ = try SOFrameTape.fusedTextOnly(text: markupForFused, name: "fused", limits: .default, budget: &unsupportedBudget); throw CheckFailure(message: "incomplete scanner published unsupported markup") }
        catch SPFailure.unsupported { }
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
                var old = try SPParser(template, mode: mode); let previous = try old.parse()
                try require(try await LiquidEngine().render(previous.template).utf8.elementsEqual(output.utf8), "native tagged comparison")
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (template, expected) in [("A{% raw %}{{ h.v }}{% endraw %}B", "A{{ h.v }}B"),
                                         ("A{% comment %}before {% comment %}inside{% endcomment %} after{% endcomment %}B", "AB"),
                                         ("A{% comment %}{% raw %}{{ protected.v }}{% endraw %}{% endcomment %}B", "AB"),
                                         ("A{%- raw -%} x {%- endraw -%} B", "AxB")] {
                let invocation = try SONativeInvocation(text: template, name: "native-opaque", limits: .default)
                let actual = try invocation.finish(mode: mode)
                let output = try await LiquidEngine().render(actual.template)
                try require(output.utf8.elementsEqual(expected.utf8), "native opaque output")
                var previous = try SPParser(template, mode: mode); let old = try previous.parse()
                try require(try await LiquidEngine().render(old.template).utf8.elementsEqual(output.utf8), "native opaque comparison")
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
                var previous = try SPParser(template, mode: mode); let old = try previous.parse()
                let oldOutput = try await LiquidEngine().render(old.template)
                try require(result == "AB" && oldOutput == result, "native inert tags")
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            let template = "A{% doc %}{{ hidden.v }}{% enddoc %}B"
            let invocation = try SONativeInvocation(text: template, name: "native-doc", limits: .default)
            let actual = try invocation.finish(mode: mode)
            let result = try await LiquidEngine().render(actual.template)
            var previous = try SPParser(template, mode: mode); let old = try previous.parse()
            let oldOutput = try await LiquidEngine().render(old.template)
            try require(result == "AB" && oldOutput == result, "native doc region")
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for template in ["before\n{{ 'unfinished }}", "before\n{% endraw %}", "{{ a {{ b }}", "{% doc invalid %}x{% enddoc %}", "{% if true %}missing"] {
                func failure(_ native: Bool) -> String {
                    do {
                        if native { let invocation = try SONativeInvocation(text: template, name: "diagnostic", limits: .default); _ = try invocation.finish(mode: mode) }
                        else { var parser = try SPParser(template, mode: mode); _ = try parser.parse() }
                        return "unexpected-success"
                    } catch let error as LiquidError { return "LiquidError:" + String(describing: error) }
                    catch { return "other:" + String(describing: error) }
                }
                let expected = failure(false), actual = failure(true)
                if template == "before\n{{ 'unfinished }}" {
                    // Explicit successor disposition: keep the historical
                    // framing rejection, but compare the native public
                    // diagnostic to the actual retained production parser.
                    let historical = LiquidError.syntax(message: "Unclosed owned frame", line: 2, column: 1)
                    try require(expected == "LiquidError:" + String(describing: historical), "historical quote rejection changed")
                    let publicReference: String
                    do {
                        _ = try LiquidTemplate(template, syntaxMode: mode)
                        throw CheckFailure(message: "Legacy unclosed quote published AST")
                    } catch let error as LiquidError {
                        publicReference = "LiquidError:" + String(describing: error)
                    }
                    try require(actual == publicReference, "native public quote diagnostic or location differs")
                } else if template == "before\n{% endraw %}" {
                    // The frozen historical framer retains its generic
                    // rejection; the native public projection now preserves
                    // the original parser's actual token location.
                    let historical = LiquidError.syntax(message: "Unexpected closing directive", line: 2, column: 1)
                    try require(expected == "LiquidError:" + String(describing: historical), "historical opaque closer rejection changed")
                    let publicReference: String
                    do {
                        _ = try LiquidTemplate(template, syntaxMode: mode)
                        throw CheckFailure(message: "Legacy orphan closer published AST")
                    } catch let error as LiquidError {
                        publicReference = "LiquidError:" + String(describing: error)
                    }
                    try require(actual == publicReference, "native public opaque closer diagnostic or location differs")
                } else if template == "{% doc invalid %}x{% enddoc %}" {
                    // Preserve historical framer evidence and compare the
                    // bounded native rejection projection to production.
                    let historical = LiquidError.syntax(message: "Syntax Error in 'doc' - Valid syntax: {% doc %}{% enddoc %}", line: 1, column: 1)
                    try require(expected == "LiquidError:" + String(describing: historical), "historical doc markup rejection changed")
                    let publicReference: String
                    do {
                        _ = try LiquidTemplate(template, syntaxMode: mode)
                        throw CheckFailure(message: "Legacy invalid doc published AST")
                    } catch let error as LiquidError {
                        publicReference = "LiquidError:" + String(describing: error)
                    }
                    try require(actual == publicReference, "native public doc markup diagnostic or location differs")
                } else {
                    try require(expected.hasPrefix("LiquidError:") && expected == actual, "native diagnostic phase and location")
                }
            }
        }
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            for (template, expected) in [("A{% liquid\n assign x = 'ok'\n echo x\n %}B", "AokB"),
                                         ("{% liquid\n if true\n echo 'yes'\n else\n echo 'no'\n endif\n %}", "yes"),
                                         ("{% liquid\n comment\n echo hidden.v\n endcomment\n echo 'ok'\n %}", "ok"),
                                         ("{% liquid\n echo '%}'\n %}", "%}")] {
                let invocation = try SONativeInvocation(text: template, name: "native-liquid", limits: .default)
                let actual = try invocation.finish(mode: mode)
                let result = try await LiquidEngine().render(actual.template)
                var previous = try SPParser(template, mode: mode); let old = try previous.parse()
                let oldOutput = try await LiquidEngine().render(old.template)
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
                    let old = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile)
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
                    _ = try LiquidTemplate(numericSource, syntaxMode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "legacy numeric line unexpectedly admitted")
                } catch let error as LiquidError { legacyError = error }
                do {
                    let invocation = try SONativeInvocation(text: numericSource, name: "r4-liquid-numeric",
                                                            diagnosticIdentity: identity, limits: .default)
                    _ = try invocation.finishRetainingDiagnostics(mode: mode, extensionProfile: profile)
                    throw CheckFailure(message: "numeric line published AST")
                } catch let diagnostic as SONativeDiagnostic {
                    guard case .liquidLineUnexpectedNumber(let value, let offset) = diagnostic.reason,
                          let projected = diagnostic.projected() as? LiquidError,
                          case .syntax(let message, let line, let column) = projected,
                          case .syntax(let oldMessage, let oldLine, let oldColumn) = legacyError else {
                        throw CheckFailure(message: "numeric line wrong typed rejection")
                    }
                    try require(diagnostic.sourceIdentity == identity && value == 7 &&
                                offset == prefix.utf8.count && message == "Unexpected token: number(7.0)" &&
                                line == 1 && column == 4 &&
                                message == oldMessage && line == oldLine && column == oldColumn,
                                "numeric line original offset vs legacy presentation")
                }
                liquidNumeric += 1
                // Negative scope witnesses: no general opaque block, no
                // malformed suffix/opening/close and no numeric precedence
                // proof after a prior statement or before lexical junk.
                for source in [
                    "{% liquid\n doc invalid\n echo hidden.v\n enddoc\n echo value\n%}",
                    "{% liquid\n raw\n echo hidden.v\n enddoc\n echo value\n%}",
                    "{% liquid\n raw\n assign x = hidden.v\n endraw\n echo value\n%}",
                    "{% liquid\n echo value\n raw\n echo hidden.v\n endraw\n%}",
                    "{% liquid\n raw\n echo hidden.v\n endraw\n echo value $junk\n%}",
                    "{% liquid\n echo value\n 7\n echo value\n%}",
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
                    liquidRefusals == 48 && liquidBudget == 12, "R4 bounded owner population")
        print("w12br4-liquid-owner-controls-ok opaque=\(liquidOpaque) numeric=\(liquidNumeric) refusals=\(liquidRefusals) budget=\(liquidBudget) cancellation=1")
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
        for template in ["A{{ 'x' }}B", "A{% comment %}{% comment %}z{% endcomment %}{% raw %}x{% endraw %}{% endcomment %}B", "{% liquid\n assign x = 'ok'\n echo x\n %}"] {
            var previous = try SPParser(template, mode: .strict2)
            let old = try previous.frame()
            let invocation = try SONativeInvocation(text: template, name: "native-body-audit", limits: .default)
            let actual = try invocation.finish(mode: .strict2)
            try require(actual.tape.frameCount == old.frames.count, "native body audit frame count")
            for index in old.frames.indices {
                let event = try actual.tape.event(at: index), frame = old.frames[index]
                try require(event.complete == frame.span.range && event.body == frame.body.range && event.parent == frame.parent, "native protected body extent")
            }
        }
        let protectedSource = "{% comment %}{% comment %}x{% endcomment %}{% raw %}r{% endraw %}{% echo 'q' %}{% endcomment %}{{ 'z' }}"
        var protectedBudget = SPBudget(bytes: protectedSource.utf8.count, ceiling: nil, checkpoint: nil)
        let protectedBuffer = try SPSourceBuffer(protectedSource, name: "protected", budget: &protectedBudget)
        let protectedTape = try SOFrameTape.experimentalFraming(source: protectedBuffer, maxDepth: 128, budget: &protectedBudget)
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
        for mode: LiquidSyntaxMode in [.lax, .strict, .strict2] {
            let trace = Trace()
            let hosts = [LiquidHostObject("hidden", properties: [LiquidHostProperty("v") { trace.hit("hidden"); return "H" }]),
                         LiquidHostObject("live", properties: [LiquidHostProperty("v") { trace.hit("live"); return "L" }])]
            let markup = "A{% comment %}{{ hidden.v }}{% endcomment %}{{ live.v }}"
            var old = try SPParser(markup, mode: mode); let oldTemplate = try old.parse().template
            var new = try SPParser(markup, mode: mode); let newTemplate = try new.parseDirect().template
            let engine = LiquidEngine()
            let oldOutput = try await engine.render(oldTemplate, hostObjects: hosts); let oldCalls = trace.take()
            let newOutput = try await engine.render(newTemplate, hostObjects: hosts); let newCalls = trace.take()
            try require(oldOutput == "AL" && newOutput == oldOutput && oldCalls == ["live"] && newCalls == oldCalls, "protected or independently authorized capability trace")
            for broken in ["{% if true %}X{% endunless %}", "{% if true %}X", "{{ 'unfinished }}"] {
                func failure(_ direct: Bool) throws -> String {
                    var parser = try SPParser(broken, mode: mode)
                    do { if direct { _ = try parser.parseDirect() } else { _ = try parser.parse() }; return "unexpected success" }
                    catch { return String(describing: error) }
                }
                let a = try failure(false); let b = try failure(true)
                try require(a != "unexpected success" && a == b, "diagnostic conservation")
            }
            let bounded = String(repeating: "a", count: 100)
            var constrained = try SPParser(bounded, mode: mode, workCeiling: bounded.utf8.count + 1)
            do { _ = try constrained.parseDirect(); throw CheckFailure(message: "exhaustion published AST") }
            catch LiquidError.limitExceeded(let name) { try require(name == "parseWork", "wrong direct exhaustion") }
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
                        let previous = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile)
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
                        _ = try syntaxFailure { _ = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile) }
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
                        let a = try syntaxFailure { _ = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile) }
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
