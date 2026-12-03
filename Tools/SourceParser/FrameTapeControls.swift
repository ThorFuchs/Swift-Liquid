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
    static func main() throws {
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
        let outputPayload = try tape.executablePayload(frame: output.frame, source: source)
        try require(source.value(outputPayload.range).string == " 'x' ", "owned output payload")
        try require(try tape.effectiveText(part: tail, source: source).map { source.value($0.range).string } == "B", "effective text")
        do { _ = try tape.executablePayload(frame: comment.frame, source: source); throw CheckFailure(message: "comment issued executable payload") }
        catch SPFailure.invalidOwnership { }
        var otherBudget = SPBudget(bytes: input.utf8.count, ceiling: nil, checkpoint: nil)
        let otherSource = try SPSourceBuffer(input, name: "root", budget: &otherBudget)
        do { _ = try tape.executablePayload(frame: output.frame, source: otherSource); throw CheckFailure(message: "cross-source span accepted") }
        catch SPFailure.invalidOwnership { }
        do { _ = try tape.part(at: 999); throw CheckFailure(message: "out-of-range part accepted") }
        catch SPFailure.invalidOwnership { }
        let malformed = "{{ 'unfinished }}"
        var malformedBudget = SPBudget(bytes: malformed.utf8.count, ceiling: nil, checkpoint: nil)
        let malformedSource = try SPSourceBuffer(malformed, name: "bad", budget: &malformedBudget)
        do { _ = try SOFrameTape.experimentalFraming(source: malformedSource, maxDepth: 128, budget: &malformedBudget); throw CheckFailure(message: "malformed source produced tape") }
        catch SPFailure.syntax { }
        print("frame-tape-controls-ok")
    }
}
