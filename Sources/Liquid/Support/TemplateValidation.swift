// SPDX-License-Identifier: Apache-2.0

internal func validateTemplate(_ ast: ASTNode, limits: LiquidLimits) throws {
    var nodes = [(ast, 0)]
    var expressions: [(LiquidExpression, Int)] = []
    while let (node, depth) = nodes.popLast() {
        try Task.checkCancellation()
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        for child in node.children {
            try Task.checkCancellation()
            nodes.append((child, depth + 1))
        }
        for expression in node.expressions {
            try Task.checkCancellation()
            expressions.append((expression, 0))
        }
    }
    while let (expression, depth) = expressions.popLast() {
        try Task.checkCancellation()
        guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
        let children: [LiquidExpression]
        switch expression {
        case .binary(let left, _, let right): children = [left, right]
        case .unknownCondition(let left, _, let right): children = [left, right]
        case .unary(_, let value): children = [value]
        case .range(let start, let end): children = [start, end]
        case .filtered(let value, let filters):
            expressions.append((value, depth + 1))
            for filter in filters {
                try Task.checkCancellation()
                for argument in filter.arguments {
                    try Task.checkCancellation()
                    expressions.append((argument, depth + 1))
                }
                for argument in filter.namedArguments {
                    try Task.checkCancellation()
                    expressions.append((argument.value, depth + 1))
                }
            }
            continue
        case .access(let value, let key, _): children = [value, key]
        case .systemAccess(let value, _): children = [value]
        case .literal, .variable: children = []
        case .call, .test: throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
        }
        expressions.append(contentsOf: children.map { ($0, depth + 1) })
    }
    try Task.checkCancellation()
}
