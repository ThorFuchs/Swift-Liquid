// SPDX-License-Identifier: Apache-2.0
// SP03.5D2B1: native final AST validation and bounded work controls.
import Foundation

private struct ValidationFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw ValidationFailure(description: why) }
}
private func expectLimit(_ resource: String, _ operation: () throws -> Void) throws {
    do {
        try operation()
        throw ValidationFailure(description: "Expected limit " + resource)
    } catch LiquidError.limitExceeded(let actual) {
        try require(actual == resource, "Wrong limit: " + actual)
    }
}
private func native(_ text: String, mode: LiquidSyntaxMode = .strict2,
                    profile: LiquidExtensionProfile = .standard, ceiling: Int? = nil,
                    limits: LiquidLimits = .default) throws -> SODirectResult {
    let invocation = try SONativeInvocation(text: text, name: "validation-control", limits: limits,
                                            workCeiling: ceiling)
    return try invocation.finish(mode: mode, extensionProfile: profile)
}

// Test-only accounting oracle, deliberately using the historical AST
// accessors rather than the production-candidate node switch.
private func expectedWork(_ ast: ASTNode) -> Int {
    var nodes = [ast]
    var expressions: [LiquidExpression] = []
    var total = 0
    while let node = nodes.popLast() {
        let children = node.children
        let ownedExpressions = node.expressions
        total += 1 + children.count + ownedExpressions.count
        nodes.append(contentsOf: children)
        expressions.append(contentsOf: ownedExpressions)
        switch node {
        case .if(_, _, let branches, _, _): total += branches.count
        case .case(_, let branches): total += branches.count
        default: break
        }
    }
    while let expression = expressions.popLast() {
        total += 1
        var children: [LiquidExpression] = []
        switch expression {
        case .binary(let left, _, let right), .unknownCondition(let left, _, let right),
             .range(let left, let right), .access(let left, let right, _):
            children = [left, right]
        case .unary(_, let value), .systemAccess(let value, _):
            children = [value]
        case .filtered(let value, let filters):
            total += filters.count
            children = [value] + filters.flatMap { $0.arguments + $0.namedArguments.map(\.value) }
        case .literal, .variable:
            break
        case .call, .test:
            preconditionFailure("Oracle only accepts standard semantic ASTs")
        }
        total += children.count
        expressions.append(contentsOf: children)
    }
    return total
}

private func exactFinalValidation(_ ast: ASTNode, limits: LiquidLimits = .default) throws {
    try validateTemplate(ast, limits: limits)
    let expected = expectedWork(ast)
    var budget = SPBudget(bytes: 32768, ceiling: expected, checkpoint: nil)
    try SONativeASTValidation.validate(ast, limits: limits, budget: &budget)
    try require(budget.work == [0, 0, 0, 0, expected, 0], "Final validation work differs from oracle")
    var short = SPBudget(bytes: 32768, ceiling: expected - 1, checkpoint: nil)
    try expectLimit("parseWork") {
        try SONativeASTValidation.validate(ast, limits: limits, budget: &short)
    }
}

@main struct NativeASTValidationControls {
    static func main() async throws {
        let variable = LiquidExpression.variable("x")
        let one = LiquidExpression.literal(.integer(1))
        let two = LiquidExpression.literal(.integer(2))
        let filtered = LiquidExpression.filtered(expr: variable, filters: [
            Filter(name: "upcase"),
            Filter(name: "append", arguments: [one],
                   namedArguments: [NamedFilterArgument(name: "key", value: two)])
        ])
        var bindings = PartialBindings()
        bindings["named"] = filtered
        bindings.withExpression = one
        bindings.forExpression = two
        let body: [ASTNode] = [
            .text("text"),
            .output(filtered),
            .if(condition: .binary(left: variable, op: .equals, right: one),
                then: [.echo(expression: variable)],
                elsif: [(.unknownCondition(left: one, name: "unknown", right: two), [.continue])],
                else: [.comment]),
            .unless(condition: .unary(op: .not, expr: variable), then: [.raw("raw")], else: []),
            .case(value: variable, branches: [.when(one, [.text("one")]), .otherwise([])]),
            .for(variable: "i", in: .range(start: one, end: two), body: [.increment(name: "i")],
                 empty: [.break], params: ForParams(condition: nil, recursive: false,
                                                        limitExpression: one, offsetExpression: two)),
            .tablerow(variable: "i", in: variable, body: [.text("cell")],
                      params: TableRowParams(cols: one, limit: two, offset: one, staticBodySegment: nil)),
            .cycle(group: variable, items: [one, two], site: CycleSiteIdentity()),
            .assign(variable: "x", value: .access(expr: variable, key: one)),
            .capture(variable: "c", body: [.decrement(name: "counter")]),
            .include(template: "p", reference: variable, with: bindings, as: nil),
            .liquid(body: [.echo(expression: .systemAccess(expr: variable, property: .plain))]),
            .ifchanged([.output(variable)])
        ]
        let wide = ASTNode.template([.output(.filtered(expr: variable,
            filters: Array(repeating: Filter(name: "upcase"), count: 1024)))])
        let synthetic: [ASTNode] = [
            .template([]), .template([.text("x")]), .template([.output(variable)]),
            .template([.output(filtered)]), .template(body), wide,
            .template([.case(value: variable, branches: Array(repeating: .otherwise([]), count: 1024))])
        ]
        var astCases = 0
        for ast in synthetic {
            try exactFinalValidation(ast)
            astCases += 1
        }

        let nested = ASTNode.template([.capture(variable: "c", body: [.text("x")])])
        let expressionDepth = ASTNode.template([.output(.access(
            expr: .access(expr: variable, key: one), key: two))])
        var depthCases = 0
        for ast in [nested, expressionDepth] {
            try exactFinalValidation(ast, limits: .init(nestingDepth: 3))
            try expectLimit("nestingDepth") { try validateTemplate(ast, limits: .init(nestingDepth: 2)) }
            var budget = SPBudget(bytes: 32768, ceiling: nil, checkpoint: nil)
            try expectLimit("nestingDepth") {
                try SONativeASTValidation.validate(ast, limits: .init(nestingDepth: 2), budget: &budget)
            }
            depthCases += 1
        }

        var rejected = 0
        for expression in [LiquidExpression.call(name: "x", arguments: []),
                           .test(expr: variable, test: .defined)] {
            let ast = ASTNode.template([.output(expression)])
            var budget = SPBudget(bytes: 32768, ceiling: nil, checkpoint: nil)
            do {
                try SONativeASTValidation.validate(ast, limits: .default, budget: &budget)
                throw ValidationFailure(description: "Nonstandard AST validated")
            } catch LiquidError.syntax(let message, nil, nil) {
                try require(message == "Expression is outside standard Liquid", "Changed rejection")
                rejected += 1
            }
        }

        // Derived ceiling is saturating, never a new public configurable limit.
        let threshold = (Int.max - 4096) / 32
        let ceilingCases = [(0, 4096), (1, 4128), (threshold, threshold * 32 + 4096),
                            (threshold + 1, Int.max), (Int.max, Int.max)]
        for (bytes, expected) in ceilingCases {
            try require(SPBudget.derivedCeiling(bytes: bytes) == expected, "Derived ceiling differs")
        }
        var capped = SPBudget(bytes: 0, ceiling: Int.max, checkpoint: nil)
        for _ in 0..<16 { try capped.step(.validation, by: 256) }
        try expectLimit("parseWork") { try capped.step(.validation) }

        let samples: [(String, LiquidSyntaxMode, LiquidExtensionProfile)] = [
            ("", .strict2, .standard), ("plain text", .strict2, .standard),
            ("{{ x }}", .strict2, .standard),
            ("{{ 'a' | upcase | append: 'b' }}", .strict2, .standard),
            ("{% assign x = 'a' %}{{ x }}", .strict2, .standard),
            ("{% capture c %}x{% endcapture %}", .strict2, .standard),
            ("{% if true %}X{% else %}Y{% endif %}", .strict2, .standard),
            ("{% case x %}{% when 1 %}A{% else %}B{% endcase %}", .strict2, .standard),
            ("{% for x in (1..3) %}{{ x }}{% endfor %}", .strict2, .standard),
            ("{% render 'p', a: x %}", .strict2, .standard),
            ("{% liquid\n assign x = 'ok'\n echo x\n %}", .strict2, .standard),
            ("{{ article.$plain }}", .strict2, .closedSystemV1),
            ("{{ 'hello' || upcase }}", .lax, .standard)
        ]
        var nativeCases = 0
        for (text, mode, profile) in samples {
            let first = try native(text, mode: mode, profile: profile)
            let final = expectedWork(first.template.ast)
            try require(first.work[SPPhase.validation.rawValue] >= final, "Native final work absent")
            try require(first.work[SPPhase.completion.rawValue] == 1, "Completion accounting differs")
            try exactFinalValidation(first.template.ast)
            let total = first.work.reduce(0, +)
            let again = try native(text, mode: mode, profile: profile, ceiling: total)
            try require(again.work == first.work && again.template.source.utf8.elementsEqual(text.utf8),
                        "Exact native budget or source custody differs")
            try expectLimit("parseWork") {
                _ = try native(text, mode: mode, profile: profile, ceiling: total - 1)
            }
            if !text.contains("{") {
                let admission = try SONativeSourceAdmission.admit(text, limit: LiquidLimits.default.sourceBytes)
                var framingBudget = SPBudget(bytes: admission.byteCount, ceiling: nil, checkpoint: nil)
                let tape = try SOFrameTape.nativeFraming(admission: admission, name: "validation-control",
                                                         limits: .default, budget: &framingBudget)
                try require(first.work[SPPhase.validation.rawValue] ==
                            framingBudget.work[SPPhase.validation.rawValue] + tape.partCount + final,
                            "Plain/empty native final traversal not charged exactly once")
            }
            nativeCases += 1
        }

        let cancelled = Task { () -> Bool in
            var budget = SPBudget(bytes: 32768, ceiling: nil, checkpoint: { phase, count in
                if phase == .validation && count >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
            })
            do {
                try SONativeASTValidation.validate(wide, limits: .default, budget: &budget)
                return false
            } catch is CancellationError {
                return budget.work[SPPhase.validation.rawValue] == 256
            } catch { return false }
        }
        let during = await cancelled.value
        try require(during, "Final-validation cancellation not terminal")
        let preCancelled = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            var budget = SPBudget(bytes: 0, ceiling: 0, checkpoint: nil)
            do {
                try SONativeASTValidation.validate(nested, limits: .init(nestingDepth: 1), budget: &budget)
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        let before = await preCancelled.value
        try require(before, "Cancellation lost precedence")

        print("native-ast-validation-controls-ok ast=\(astCases) depth=\(depthCases) rejected=\(rejected) ceiling=\(ceilingCases.count + 1) native=\(nativeCases) cancellation=2")
    }
}
