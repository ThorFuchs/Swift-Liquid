// SPDX-License-Identifier: Apache-2.0
import Foundation
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Typed filter arguments")
struct FilterArgumentAccessorTests {
    @Test("LiquidValue accessors never coerce between cases")
    func valueAccessors() {
        #expect(LiquidValue.string("7").stringValue == "7")
        #expect(LiquidValue.string("7").int64Value == nil)
        #expect(LiquidValue.integer(7).int64Value == 7)
        #expect(LiquidValue.integer(7).stringValue == nil)
        #expect(LiquidValue.number(1.5).int64Value == nil)
        #expect(LiquidValue.number(1.5).doubleValue == 1.5)
        #expect(LiquidValue.integer(3).doubleValue == 3)
        #expect(LiquidValue.integer(Int64.max).doubleValue == nil)
        #expect(LiquidValue.bool(false).boolValue == false)
        #expect(LiquidValue.null.boolValue == nil)
        #expect(LiquidValue.array([1, 2]).arrayValue == [1, 2])
        #expect(LiquidValue.object(["a": 1]).objectValue == ["a": 1])
        #expect(LiquidValue.null.isNull)
        #expect(!LiquidValue.string("").isNull)
    }

    @Test("Positional accessors check presence and type")
    func positional() throws {
        let arguments = LiquidFilterArguments(["x", 3, 2.5, true])
        #expect(arguments.count == 4)
        #expect(try arguments.string(0) == "x")
        #expect(try arguments.int(1) == 3)
        #expect(try arguments.double(1) == 3)
        #expect(try arguments.double(2) == 2.5)
        #expect(try arguments.bool(3))
        #expect(try arguments.string(4, default: "d") == "d")
        #expect(arguments.value(9) == nil)
        #expect(throws: LiquidCallbackFailure("argument 2 must be a string, got an integer")) { try arguments.string(1) }
        #expect(throws: LiquidCallbackFailure("argument 5 is missing; expected an integer")) { try arguments.int(4) }
        #expect(throws: LiquidCallbackFailure("argument 1 must be an integer, got a string")) { try arguments.int(0, default: 1) }
        #expect(throws: LiquidCallbackFailure("argument 3 must be an integer, got a number")) { try arguments.int(2) }
    }

    @Test("Named accessors use defaults and reject other types")
    func named() throws {
        let arguments = LiquidFilterArguments(named: ["limit": 5, "label": .null])
        #expect(try arguments.int(named: "limit", default: 10) == 5)
        #expect(try arguments.int(named: "offset", default: 0) == 0)
        #expect(throws: LiquidCallbackFailure("argument 'label' must be a string, got nil")) {
            try arguments.string(named: "label", default: "")
        }
        #expect(throws: LiquidCallbackFailure("unknown named argument 'label'")) { try arguments.rejectUnknownNamed(["limit"]) }
        try arguments.rejectUnknownNamed(["limit", "label"])
        #expect(throws: LiquidCallbackFailure("expected at most 0 positional arguments, got 1")) {
            try LiquidFilterArguments(["a"]).rejectExtraPositional(beyond: 0)
        }
    }

    @Test("A typed-argument failure inside a filter is recoverable like any filter failure")
    func failureInsideFilter() async throws {
        let engine = try LiquidEngine(filters: [
            LiquidFilter("repeat_text") { input, positional, named in
                let arguments = LiquidFilterArguments(positional, named: named)
                let count = try arguments.int(0)
                let separator = try arguments.string(named: "separator", default: "")
                return .string(Array(repeating: input.stringValue ?? "", count: Int(count)).joined(separator: separator))
            }
        ])
        #expect(try await engine.render(template: "{{ 'ab' | repeat_text: 3, separator: '-' }}") == "ab-ab-ab")
        let result = try await engine.renderWithDiagnostics(template: "[{{ 'ab' | repeat_text: 'x' }}]")
        #expect(result.diagnostics.count == 1)
        #expect(result.diagnostics.first?.message.contains("argument 1 must be an integer, got a string") == true)
        await #expect(throws: (any Error).self) { try await engine.render(template: "{{ 'ab' | repeat_text }}") }
    }
}
