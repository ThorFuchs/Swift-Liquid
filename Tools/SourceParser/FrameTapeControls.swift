// SPDX-License-Identifier: Apache-2.0
// Experimental shared-boundary controls, not linked by Liquid.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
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
                try require(ai.variableRoots == bi.variableRoots && ai.filters == bi.filters && ai.partials == bi.partials, "direct assembler inspection")
                let ad = try engine.inspectDependencies(expected.template, templates: [:]); let bd = try engine.inspectDependencies(actual.template, templates: [:])
                try require(ad.edges.count == bd.edges.count, "direct assembler dependencies")
            }
        }
        print("frame-tape-controls-ok size=\(MemoryLayout<SOFrameEvent>.size) stride=\(MemoryLayout<SOFrameEvent>.stride) alignment=\(MemoryLayout<SOFrameEvent>.alignment)")
    }
}
