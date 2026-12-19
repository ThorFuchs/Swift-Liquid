// SPDX-License-Identifier: Apache-2.0
// Whether a loop body reads its implicit loop object (forloop, tablerowloop).
// The parser records the answer on the loop's parameters so the renderer does
// not walk the body again on every render; the renderer still falls back to
// these functions for loops built without a recorded answer.

internal func nodesReferenceVariable(named variableName: String, _ nodes: [ASTNode]) -> Bool {
    var stack = nodes

    while let node = stack.popLast() {
        switch node {
        case .include:
            return true

        default:
            break
        }

        for expression in node.expressions {
            if expressionReferencesVariable(expression, named: variableName) {
                return true
            }
        }

        stack.append(contentsOf: node.children)
    }

    return false
}

internal func expressionReferencesVariable(_ expression: LiquidExpression, named variableName: String) -> Bool {
    switch expression {
    case .literal:
        return false

    case .variable(let name):
        // name == variableName, or name starts with variableName followed by "."
        let nameBytes = name.string.utf8
        let wanted = variableName.utf8
        guard nameBytes.starts(with: wanted) else { return false }
        return nameBytes.count == wanted.count || nameBytes[nameBytes.index(nameBytes.startIndex, offsetBy: wanted.count)] == UInt8(ascii: ".")

    case .binary(let left, _, let right):
        return expressionReferencesVariable(left, named: variableName)
            || expressionReferencesVariable(right, named: variableName)

    case .unknownCondition(let left, _, let right):
        return expressionReferencesVariable(left, named: variableName)
            || expressionReferencesVariable(right, named: variableName)

    case .unary(_, let expr):
        return expressionReferencesVariable(expr, named: variableName)

    case .range(let start, let end):
        return expressionReferencesVariable(start, named: variableName)
            || expressionReferencesVariable(end, named: variableName)

    case .filtered(let expr, let filters):
        if expressionReferencesVariable(expr, named: variableName) {
            return true
        }
        for filter in filters {
            for argument in filter.arguments where expressionReferencesVariable(argument, named: variableName) {
                return true
            }
            for argument in filter.namedArguments where expressionReferencesVariable(argument.value, named: variableName) {
                return true
            }
        }
        return false

    case .test(let expr, _):
        return expressionReferencesVariable(expr, named: variableName)

    case .access(let expr, let key, _):
        return expressionReferencesVariable(expr, named: variableName)
            || expressionReferencesVariable(key, named: variableName)

    case .systemAccess(let expr, _):
        return expressionReferencesVariable(expr, named: variableName)

    case .call(_, let arguments):
        for argument in arguments where expressionReferencesVariable(argument.value, named: variableName) {
            return true
        }
        return false
    }
}
