// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+Expressions.swift
//  LiquidRenderer
//
//

import Foundation

extension Renderer {
    // MARK: - LiquidExpression Evaluation

    internal func renderExpression(_ expression: LiquidExpression) async throws -> String {
        return try await renderExpressionFast(expression)
    }

    @inline(__always)
    internal func renderExpressionFast(_ expression: LiquidExpression) async throws -> String {
        switch expression {
        case .literal(let value):
            return try renderStringify(try evaluateValue(value))
        case .variable(let name):
            return try renderStringify(ordinaryHostValue(context.getVariable(name.string) ?? .null))
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return try renderStringify(value ?? .null)
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return try renderStringify(context.getVariable(path) ?? .null)
            }
            return try renderStringify(try await evaluateExpressionFast(expression))
        case .filtered(let expr, let filters):
            let baseValue = try await evaluateFilteredBaseValueFast(expr)
            let renderedValue = try await evaluateFilteredValue(baseValue: baseValue, filters: filters)
            return try renderStringify(renderedValue)
        default:
            return try renderStringify(try await evaluateExpressionFast(expression))
        }
    }

    @inline(__always)



    internal func evaluateExpression(_ expression: LiquidExpression) async throws -> RuntimeValue {
        return try await evaluateExpressionFast(expression)
    }

    internal func evaluateExpressionFast(_ expression: LiquidExpression) async throws -> RuntimeValue {
        let value = try await evaluateExpressionCore(expression)
        assertLiquidIntegerDomain(value, String(describing: expression).prefix(160).description)
        return value
    }

    private func evaluateExpressionCore(_ expression: LiquidExpression) async throws -> RuntimeValue {
        try budget.step()
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)

        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)

        case .systemAccess(let base, let property):
            return try systemAccess(property, from: try await evaluateExpressionFast(base))

        case .access(let expr, let key, let command):
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            // Handle bracket notation sentinel: .access(.variable(""), key)
            // [expr] means indirect lookup: evaluate expr, use result as variable name
            if case .variable(let name) = expr, name.string.isEmpty {
                let keyValue = try await evaluateExpressionFast(key)
                let varName = stringify(keyValue)
                return try ordinaryHostValue(context.getLiteralVariable(varName) ?? .null)
            }
            if hostContextEnabled, case .variable(let name) = expr,
               let object = context.getLiteralVariable(name.string)?.hostObjectValue {
                try budget.step()
                if object.booleanValue != nil || object.numberValue != nil || object.stringValue != nil {
                    _ = try await evaluateExpressionFast(key)
                    return .null
                }
                if case .literal(.string(let keyName)) = key {
                    return try await hostProperty(object, key: keyName.string)
                }
                let dynamic = systemPrimary(try await evaluateExpressionFast(key))
                if let string = dynamic.stringValue { return try await hostProperty(object, key: string) }
                guard object.indexer != nil else { throw LiquidError.invalidValue("Host properties require a string key") }
                if dynamic.isBool { return try await hostIndex(object, key: .other) }
                if let integer = dynamic.int64Value { return try await hostIndex(object, key: .integer(integer)) }
                return try await hostIndex(object, key: .other)
            }
            let unconvertedBase = try await evaluateExpressionFast(expr)
            if hostOpaqueContextEnabled, let opaque = unconvertedBase.hostOpaqueValue {
                return try hostOpaqueAccess(opaque, key: try await evaluateExpressionFast(key))
            }
            if hostNodeContextEnabled, let node = unconvertedBase.hostNodeValue {
                return try await hostNodeAccess(node, key: try await evaluateExpressionFast(key))
            }
            if hostSequenceContextEnabled, let sequence = unconvertedBase.hostSequenceValue {
                return try hostSequenceAccess(sequence, key: try await evaluateExpressionFast(key))
            }
            if unconvertedBase.isHostBoolean || unconvertedBase.isHostNumber || (boxedStringContextEnabled && unconvertedBase.isHostString) {
                _ = try await evaluateExpressionFast(key)
                return .null
            }
            let baseValue = systemPrimary(unconvertedBase)
            switch key {
            case .literal(.string(let keyName)):
                return try ordinaryHostValue(evaluateAccessValueWithStringKey(baseValue: baseValue, key: keyName.string, command: command))
            case .literal(.number(let number, _)):
                return try ordinaryHostValue(evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: number) ?? Int64.max))
            default:
                let keyValue = try await evaluateExpressionFast(key)
                return try await ordinaryHostValue(evaluateAccessValueWithKey(baseValue: baseValue, keyValue: keyValue))
            }

        case .filtered(let expr, let filters):
            let baseValue = try await evaluateFilteredBaseValueFast(expr)
            return try await evaluateFilteredValue(baseValue: baseValue, filters: filters)

        case .binary(let left, let op, let right):
            let leftValue = try await evaluateExpressionFast(left)
            if op == .and && !isTruthy(leftValue) { return false }
            if op == .or && isTruthy(leftValue) { return true }
            let rightValue = try await evaluateExpressionFast(right)
            return try await evaluateBinaryValues(leftValue: leftValue, op: op, rightValue: rightValue)

        case .unknownCondition(let left, let name, let right):
            _ = try await evaluateExpressionFast(left)
            _ = try await evaluateExpressionFast(right)
            throw RenderError.custom("Unknown operator \(name.string)")

        case .unary(let op, let expr):
            let exprValue = try await evaluateExpressionFast(expr)
            return try await evaluateUnaryValue(op: op, value: exprValue)

        case .range(let start, let end):
            return try await evaluateRange(start: start, end: end)

        case .test(let expr, let test):
            let exprValue = try await evaluateExpressionFast(expr)
            return try await evaluateTestValue(exprValue: exprValue, test: test)

        case .call(let name, let arguments):
            return try await evaluateCall(name: name, arguments: arguments, fast: true)
        }
    }





    internal func evaluateValue(_ value: Value) throws -> RuntimeValue {
        switch value {
        case .string(let str):
            return .string(str.string)
        case .number(let num, let isFloat):
            // Use source literal info to distinguish Int (5) from Float (5.0)
            if isFloat {
                return .number(num)  // Keep as Double — source had decimal point
            }
            // Integer literal — convert to Int64 for proper stringification
            if num == floor(num), !num.isInfinite, !num.isNaN,
               num >= Double(Int64.min), num < Double(Int64.max) {
                return .integer(Int64(num))
            }
            return .number(num)
        case .integer(let value): return .integer(value)
        case .boolean(let bool):
            return .bool(bool)
        case .special(let value):
            return .special(value)
        case .null:
            return .null
        case .array(let values):
            return try .array(values.map { try evaluateValue($0) })
        case .dictionary(let dict):
            var result: [String: RuntimeValue] = [:]
            for (key, val) in dict {
                result[key] = try evaluateValue(val)
            }
            return .record(result)
        }
    }

    internal func evaluateAccess(expr: LiquidExpression, key: LiquidExpression) async throws -> RuntimeValue {
        let object = try await evaluateExpression(expr)
        let keyValue = try await evaluateExpression(key)
        return try await evaluateAccessValueWithKey(baseValue: object, keyValue: keyValue)
    }

    internal func evaluateAccessValue(baseValue: RuntimeValue, key: LiquidExpression) async throws -> RuntimeValue {
        switch key {
        case .literal(.string(let keyName)):
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: keyName.string)
        case .literal(.number(let number, _)):
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: number) ?? Int64.max)
        default:
            let keyValue = try await evaluateExpression(key)
            return try await evaluateAccessValueWithKey(baseValue: baseValue, keyValue: keyValue)
        }
    }

    internal func evaluateAccessValueWithKey(baseValue: RuntimeValue, keyValue: RuntimeValue) async throws -> RuntimeValue {
        let keyValue = systemPrimary(keyValue)
        // Ruby Liquid does not stringify a range into a hash key or use it
        // as an array slice when it appears in bracket lookup.
        if keyValue.isRange { return .null }
        if let index = keyValue.int64Value {
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: index)
        }
        if let index = keyValue.doubleValue {
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: index) ?? Int64.max)
        }
        if let key = keyValue.stringValue {
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: key)
        }
        if let key = keyValue.safeHTMLValue {
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: key.value)
        }

        return evaluateAccessValueWithStringKey(baseValue: baseValue, key: stringify(keyValue))
    }

    @inline(__always)
    internal func evaluateAccessValueWithIndex(baseValue: RuntimeValue, index: Int64) -> RuntimeValue {
        let baseValue = systemPrimary(baseValue)
        if let selfValue = baseValue.selfValue { return selfValue.lookup(String(index)) ?? .null }
        guard let array = baseValue.arrayValue else {
            return .null
        }
        // Support negative indexing (Shopify behavior: a[-1] is last element)
        let size = array.count.liquidInteger
        let resolvedIndex = index < 0 ? size + index : index
        guard resolvedIndex >= 0 && resolvedIndex < size else {
            return .null
        }
        return array[Int(resolvedIndex)]
    }

    @inline(__always)
    internal func evaluateAccessValueWithStringKey(baseValue: RuntimeValue, key: String, command: Bool = false) -> RuntimeValue {
        let baseValue = systemPrimary(baseValue)
        if let selfValue = baseValue.selfValue { return selfValue.lookup(key) ?? .null }
        if let range = baseValue.rangeValue {
            guard command, let value = range.commandValue(for: key) else { return .null }
            return .integer(value)
        }
        // Dictionary lookup takes priority — enables forloop.first, forloop.last, forloop.length
        if let val = dictValue(baseValue, forKey: key) { return val }
        if isDictLike(baseValue) { /* key not found, fall through */ }
        if key == "size" {
            return command ? runtimeSizeProperty(baseValue) ?? .null : .null
        }
        if key == "length" { return .null }
        // Bracket lookup addresses a key; only dotted command access may
        // invoke collection first/last when no dictionary key exists.
        if !command && (key == "first" || key == "last") { return .null }
        if key == "first" {
            if let array = baseValue.arrayValue, !array.isEmpty {
                return array[0]
            }
            if let pairs = orderedDictPairs(baseValue), let first = pairs.first {
                return .array([.string(first.0), first.1])
            }
            return .null
        }
        if key == "last" {
            if let array = baseValue.arrayValue, !array.isEmpty {
                return array[array.count - 1]
            }
            // Note: .last is NOT supported for hashes in Shopify Liquid (only .first is)
            return .null
        }

        return baseValue.reflectedChild(key) ?? ""
    }

    internal func evaluateFiltered(expr: LiquidExpression, filters: [Filter]) async throws -> RuntimeValue {
        let value = try await evaluateExpression(expr)
        return try await evaluateFilteredValue(baseValue: value, filters: filters)
    }

    @inline(__always)
    internal func evaluateFilteredBaseValueFast(_ expression: LiquidExpression) async throws -> RuntimeValue {
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)
        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            return try await evaluateExpressionFast(expression)
        default:
            return try await evaluateExpressionFast(expression)
        }
    }

    internal func evaluateFilteredValue(baseValue: RuntimeValue, filters: [Filter]) async throws -> RuntimeValue {
        return try await evaluateFilteredValueFast(baseValue: baseValue, filters: filters)
    }

    @inline(__always)
    internal func evaluateFilteredValueFast(baseValue: RuntimeValue, filters: [Filter]) async throws -> RuntimeValue {
        switch filters.count {
        case 0:
            return baseValue
        case 1:
            return try await applyFilterFast(filters[0], to: baseValue)
        default:
            var value = baseValue
            for filter in filters {
                value = try await applyFilterFast(filter, to: value)
            }
            return value
        }
    }

    internal func evaluateBinary(left: LiquidExpression, op: BinaryOp, right: LiquidExpression) async throws -> RuntimeValue {
        let leftValue = try await evaluateExpression(left)
        let rightValue = try await evaluateExpression(right)
        return try await evaluateBinaryValues(leftValue: leftValue, op: op, rightValue: rightValue)
    }

    internal func evaluateBinaryValues(leftValue: RuntimeValue, op: BinaryOp, rightValue: RuntimeValue) async throws -> RuntimeValue {
        switch op {
        case .equals:
            return try .bool(isEqual(leftValue, rightValue))
        case .notEquals:
            return try .bool(!isEqual(leftValue, rightValue))
        case .lessThan:
            return try .bool(isLess(leftValue, rightValue))
        case .lessThanOrEqual:
            return try .bool(isLessEqual(leftValue, rightValue))
        case .greaterThan:
            return try .bool(isGreater(leftValue, rightValue))
        case .greaterThanOrEqual:
            return try .bool(isGreaterEqual(leftValue, rightValue))
        case .and:
            return .bool(isTruthy(leftValue) && isTruthy(rightValue))
        case .or:
            return .bool(isTruthy(leftValue) || isTruthy(rightValue))
        case .contains:
            return try .bool(contains(leftValue, rightValue))
        case .plus:
            return try add(leftValue, rightValue)
        case .minus:
            return try subtract(leftValue, rightValue)
        case .multiply:
            return try multiply(leftValue, rightValue)
        case .divide:
            return try divide(leftValue, rightValue)
        case .modulo:
            return try modulo(leftValue, rightValue)
        }
    }

    internal func evaluateUnary(op: UnaryOp, expr: LiquidExpression) async throws -> RuntimeValue {
        let value = try await evaluateExpression(expr)
        return try await evaluateUnaryValue(op: op, value: value)
    }

    internal func evaluateUnaryValue(op: UnaryOp, value: RuntimeValue) async throws -> RuntimeValue {
        switch op {
        case .not:
            return .bool(!isTruthy(value))
        case .negate:
            guard let num = value.doubleValue else {
                throw RenderError.typeError(expected: "number", actual: "\(value.legacyTypeName)", operation: "negation")
            }
            return .number(-num)
        }
    }

    internal func evaluateRange(start: LiquidExpression, end: LiquidExpression) async throws -> RuntimeValue {
        let startValue = try await evaluateExpression(start)
        let endValue = try await evaluateExpression(end)
        if startValue.isDouble, case .literal = start {} else if startValue.isDouble {
            throw RenderError.custom("invalid integer")
        }
        if endValue.isDouble, case .literal = end {} else if endValue.isDouble {
            throw RenderError.custom("invalid integer")
        }
        return try await evaluateRangeValues(startValue: startValue, endValue: endValue)
    }

    internal func evaluateRangeValues(startValue: RuntimeValue, endValue: RuntimeValue) async throws -> RuntimeValue {
        // Coerce to numeric: non-numeric strings → 0, nil → 0
        // Check upper-bound presence before converting either value so an
        // absent upper bound keeps its established error precedence.
        let endIsNull = systemPrimary(endValue).isNull
        guard endIsNull || numericValue(endValue) != nil else { return RuntimeValue.array([]) }
        let startInt = try rangeInteger(startValue) ?? 0
        let endInt: Int64
        if endIsNull {
            endInt = 0
        } else {
            guard let integer = try rangeInteger(endValue) else { return RuntimeValue.array([]) }
            endInt = integer
        }

        if startInt > endInt {
            return .range(RuntimeRange(start: startInt, end: endInt))
        }
        let (distance, overflow) = endInt.subtractingReportingOverflow(startInt)
        guard !overflow, distance < budget.limits.loopIterations.liquidInteger else { throw RenderError.custom("Range exceeds iteration limit") }
        return .range(RuntimeRange(start: startInt, end: endInt))
    }

    private func rangeInteger(_ input: RuntimeValue) throws -> Int64? {
        let value = systemPrimary(input)
        // Dynamic casts from NSNumber can make booleans and floats look like
        // integers, so the native integer fast path requires exact type identity.
        if value.isInteger, let integer = value.int64Value {
            return integer
        }
        if let string = value.stringValue, let integer = try exactRangeStringInteger(string) {
            return integer
        }
        if let string = value.safeHTMLValue, let integer = Int64(string.value) {
            return integer
        }
        guard let number = numericValue(value) else { return nil }
        guard let integer = Int64(exactly: number.rounded(.towardZero)) else {
            throw RenderError.custom("Range bound exceeds integer range")
        }
        return integer
    }

    private func exactRangeStringInteger(_ text: String) throws -> Int64? {
        // Preserve the decimal path used by coercedNumericString.
        if text.contains("."), let decimal = Double(text), decimal.isFinite {
            return nil
        }
        let scalars = text.unicodeScalars.drop(while: { [9, 10, 11, 12, 13, 32].contains($0.value) })
        var prefix = ""
        var hasDigits = false
        for scalar in scalars {
            if prefix.isEmpty && (scalar == "+" || scalar == "-") {
                prefix.unicodeScalars.append(scalar)
            } else if (48...57).contains(scalar.value) {
                prefix.unicodeScalars.append(scalar)
                hasDigits = true
            } else {
                break
            }
        }
        if let integer = Int64(prefix) { return integer }
        if hasDigits { throw RenderError.custom("Range bound exceeds integer range") }
        return nil
    }

    internal func evaluateTest(expr: LiquidExpression, test: TestOp) async throws -> RuntimeValue {
        let value = try await evaluateExpression(expr)
        return try await evaluateTestValue(exprValue: value, test: test)
    }

    internal func evaluateTestValue(exprValue: RuntimeValue, test: TestOp) async throws -> RuntimeValue {
        switch test {
        case .defined:
            return .bool(!(exprValue.isNull) && exprValue.stringValue != "")
        case .undefined:
            return .bool((exprValue.isNull) || exprValue.stringValue == "")
        case .empty:
            return .bool(isEmpty(exprValue))
        case .blank:
            return .bool(isBlank(exprValue))
        case .present:
            return .bool(!isEmpty(exprValue))
        case .number:
            return .bool(exprValue.isDouble)
        case .string:
            return .bool(exprValue.isString)
        case .array:
            return .bool(exprValue.isArray)
        case .boolean:
            return .bool(exprValue.isBool)
        case .object:
            return .bool(exprValue.isRecord || exprValue.isObject)
        case .odd:
            guard let num = exprValue.doubleValue else { return false }
            // Same result as Int(num) % 2 for every value that fits, without trapping.
            return .bool(num.rounded(.towardZero).truncatingRemainder(dividingBy: 2) == 1)
        case .even:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num.rounded(.towardZero).truncatingRemainder(dividingBy: 2) == 0)
        case .positive:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num > 0)
        case .negative:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num < 0)
        case .zero:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num == 0)
        case .iterable:
            return .bool(exprValue.isArray || exprValue.isString)
        case .finite:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num.isFinite)
        }
    }

    internal func evaluateCall(
        name: InlineString,
        arguments: [CallArgument],
        fast: Bool
    ) async throws -> RuntimeValue {
        throw RenderError.custom("Function calls are not part of standard Liquid")
    }


}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    internal func renderExpression(_ expression: LiquidExpression) throws -> String {
        return try renderExpressionFast(expression)
    }

    @inline(__always)
    internal func renderExpressionFast(_ expression: LiquidExpression) throws -> String {
        switch expression {
        case .literal(let value):
            return try renderStringify(try evaluateValue(value))
        case .variable(let name):
            return try renderStringify(ordinaryHostValue(context.getVariable(name.string) ?? .null))
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return try renderStringify(value ?? .null)
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return try renderStringify(context.getVariable(path) ?? .null)
            }
            return try renderStringify(try evaluateExpressionFast(expression))
        case .filtered(let expr, let filters):
            let baseValue = try evaluateFilteredBaseValueFast(expr)
            let renderedValue = try evaluateFilteredValue(baseValue: baseValue, filters: filters)
            return try renderStringify(renderedValue)
        default:
            return try renderStringify(try evaluateExpressionFast(expression))
        }
    }

    internal func evaluateExpression(_ expression: LiquidExpression) throws -> RuntimeValue {
        return try evaluateExpressionFast(expression)
    }

    internal func evaluateExpressionFast(_ expression: LiquidExpression) throws -> RuntimeValue {
        let value = try evaluateExpressionCore(expression)
        assertLiquidIntegerDomain(value, String(describing: expression).prefix(160).description)
        return value
    }

    private func evaluateExpressionCore(_ expression: LiquidExpression) throws -> RuntimeValue {
        try budget.step()
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)

        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)

        case .systemAccess(let base, let property):
            return try systemAccess(property, from: try evaluateExpressionFast(base))

        case .access(let expr, let key, let command):
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            // Handle bracket notation sentinel: .access(.variable(""), key)
            // [expr] means indirect lookup: evaluate expr, use result as variable name
            if case .variable(let name) = expr, name.string.isEmpty {
                let keyValue = try evaluateExpressionFast(key)
                let varName = stringify(keyValue)
                return try ordinaryHostValue(context.getLiteralVariable(varName) ?? .null)
            }
            if hostContextEnabled, case .variable(let name) = expr,
               let object = context.getLiteralVariable(name.string)?.hostObjectValue {
                try budget.step()
                if object.booleanValue != nil || object.numberValue != nil || object.stringValue != nil {
                    _ = try evaluateExpressionFast(key)
                    return .null
                }
                if case .literal(.string(let keyName)) = key {
                    return try hostProperty(object, key: keyName.string)
                }
                let dynamic = systemPrimary(try evaluateExpressionFast(key))
                if let string = dynamic.stringValue { return try hostProperty(object, key: string) }
                guard object.indexer != nil else { throw LiquidError.invalidValue("Host properties require a string key") }
                if dynamic.isBool { return try hostIndex(object, key: .other) }
                if let integer = dynamic.int64Value { return try hostIndex(object, key: .integer(integer)) }
                return try hostIndex(object, key: .other)
            }
            let unconvertedBase = try evaluateExpressionFast(expr)
            if hostOpaqueContextEnabled, let opaque = unconvertedBase.hostOpaqueValue {
                return try hostOpaqueAccess(opaque, key: try evaluateExpressionFast(key))
            }
            if hostNodeContextEnabled, let node = unconvertedBase.hostNodeValue {
                return try hostNodeAccess(node, key: try evaluateExpressionFast(key))
            }
            if hostSequenceContextEnabled, let sequence = unconvertedBase.hostSequenceValue {
                return try hostSequenceAccess(sequence, key: try evaluateExpressionFast(key))
            }
            if unconvertedBase.isHostBoolean || unconvertedBase.isHostNumber || (boxedStringContextEnabled && unconvertedBase.isHostString) {
                _ = try evaluateExpressionFast(key)
                return .null
            }
            let baseValue = systemPrimary(unconvertedBase)
            switch key {
            case .literal(.string(let keyName)):
                return try ordinaryHostValue(evaluateAccessValueWithStringKey(baseValue: baseValue, key: keyName.string, command: command))
            case .literal(.number(let number, _)):
                return try ordinaryHostValue(evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: number) ?? Int64.max))
            default:
                let keyValue = try evaluateExpressionFast(key)
                return try ordinaryHostValue(evaluateAccessValueWithKey(baseValue: baseValue, keyValue: keyValue))
            }

        case .filtered(let expr, let filters):
            let baseValue = try evaluateFilteredBaseValueFast(expr)
            return try evaluateFilteredValue(baseValue: baseValue, filters: filters)

        case .binary(let left, let op, let right):
            let leftValue = try evaluateExpressionFast(left)
            if op == .and && !isTruthy(leftValue) { return false }
            if op == .or && isTruthy(leftValue) { return true }
            let rightValue = try evaluateExpressionFast(right)
            return try evaluateBinaryValues(leftValue: leftValue, op: op, rightValue: rightValue)

        case .unknownCondition(let left, let name, let right):
            _ = try evaluateExpressionFast(left)
            _ = try evaluateExpressionFast(right)
            throw RenderError.custom("Unknown operator \(name.string)")

        case .unary(let op, let expr):
            let exprValue = try evaluateExpressionFast(expr)
            return try evaluateUnaryValue(op: op, value: exprValue)

        case .range(let start, let end):
            return try evaluateRange(start: start, end: end)

        case .test(let expr, let test):
            let exprValue = try evaluateExpressionFast(expr)
            return try evaluateTestValue(exprValue: exprValue, test: test)

        case .call(let name, let arguments):
            return try evaluateCall(name: name, arguments: arguments, fast: true)
        }
    }

    internal func evaluateAccess(expr: LiquidExpression, key: LiquidExpression) throws -> RuntimeValue {
        let object = try evaluateExpression(expr)
        let keyValue = try evaluateExpression(key)
        return try evaluateAccessValueWithKey(baseValue: object, keyValue: keyValue)
    }

    internal func evaluateAccessValue(baseValue: RuntimeValue, key: LiquidExpression) throws -> RuntimeValue {
        switch key {
        case .literal(.string(let keyName)):
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: keyName.string)
        case .literal(.number(let number, _)):
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: number) ?? Int64.max)
        default:
            let keyValue = try evaluateExpression(key)
            return try evaluateAccessValueWithKey(baseValue: baseValue, keyValue: keyValue)
        }
    }

    internal func evaluateAccessValueWithKey(baseValue: RuntimeValue, keyValue: RuntimeValue) throws -> RuntimeValue {
        let keyValue = systemPrimary(keyValue)
        // Ruby Liquid does not stringify a range into a hash key or use it
        // as an array slice when it appears in bracket lookup.
        if keyValue.isRange { return .null }
        if let index = keyValue.int64Value {
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: index)
        }
        if let index = keyValue.doubleValue {
            return evaluateAccessValueWithIndex(baseValue: baseValue, index: integerValue(double: index) ?? Int64.max)
        }
        if let key = keyValue.stringValue {
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: key)
        }
        if let key = keyValue.safeHTMLValue {
            return evaluateAccessValueWithStringKey(baseValue: baseValue, key: key.value)
        }

        return evaluateAccessValueWithStringKey(baseValue: baseValue, key: stringify(keyValue))
    }

    internal func evaluateFiltered(expr: LiquidExpression, filters: [Filter]) throws -> RuntimeValue {
        let value = try evaluateExpression(expr)
        return try evaluateFilteredValue(baseValue: value, filters: filters)
    }

    @inline(__always)
    internal func evaluateFilteredBaseValueFast(_ expression: LiquidExpression) throws -> RuntimeValue {
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)
        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            return try evaluateExpressionFast(expression)
        default:
            return try evaluateExpressionFast(expression)
        }
    }

    internal func evaluateFilteredValue(baseValue: RuntimeValue, filters: [Filter]) throws -> RuntimeValue {
        return try evaluateFilteredValueFast(baseValue: baseValue, filters: filters)
    }

    @inline(__always)
    internal func evaluateFilteredValueFast(baseValue: RuntimeValue, filters: [Filter]) throws -> RuntimeValue {
        switch filters.count {
        case 0:
            return baseValue
        case 1:
            return try applyFilterFast(filters[0], to: baseValue)
        default:
            var value = baseValue
            for filter in filters {
                value = try applyFilterFast(filter, to: value)
            }
            return value
        }
    }

    internal func evaluateBinary(left: LiquidExpression, op: BinaryOp, right: LiquidExpression) throws -> RuntimeValue {
        let leftValue = try evaluateExpression(left)
        let rightValue = try evaluateExpression(right)
        return try evaluateBinaryValues(leftValue: leftValue, op: op, rightValue: rightValue)
    }

    internal func evaluateBinaryValues(leftValue: RuntimeValue, op: BinaryOp, rightValue: RuntimeValue) throws -> RuntimeValue {
        switch op {
        case .equals:
            return try .bool(isEqual(leftValue, rightValue))
        case .notEquals:
            return try .bool(!isEqual(leftValue, rightValue))
        case .lessThan:
            return try .bool(isLess(leftValue, rightValue))
        case .lessThanOrEqual:
            return try .bool(isLessEqual(leftValue, rightValue))
        case .greaterThan:
            return try .bool(isGreater(leftValue, rightValue))
        case .greaterThanOrEqual:
            return try .bool(isGreaterEqual(leftValue, rightValue))
        case .and:
            return .bool(isTruthy(leftValue) && isTruthy(rightValue))
        case .or:
            return .bool(isTruthy(leftValue) || isTruthy(rightValue))
        case .contains:
            return try .bool(contains(leftValue, rightValue))
        case .plus:
            return try add(leftValue, rightValue)
        case .minus:
            return try subtract(leftValue, rightValue)
        case .multiply:
            return try multiply(leftValue, rightValue)
        case .divide:
            return try divide(leftValue, rightValue)
        case .modulo:
            return try modulo(leftValue, rightValue)
        }
    }

    internal func evaluateUnary(op: UnaryOp, expr: LiquidExpression) throws -> RuntimeValue {
        let value = try evaluateExpression(expr)
        return try evaluateUnaryValue(op: op, value: value)
    }

    internal func evaluateUnaryValue(op: UnaryOp, value: RuntimeValue) throws -> RuntimeValue {
        switch op {
        case .not:
            return .bool(!isTruthy(value))
        case .negate:
            guard let num = value.doubleValue else {
                throw RenderError.typeError(expected: "number", actual: "\(value.legacyTypeName)", operation: "negation")
            }
            return .number(-num)
        }
    }

    internal func evaluateRange(start: LiquidExpression, end: LiquidExpression) throws -> RuntimeValue {
        let startValue = try evaluateExpression(start)
        let endValue = try evaluateExpression(end)
        if startValue.isDouble, case .literal = start {} else if startValue.isDouble {
            throw RenderError.custom("invalid integer")
        }
        if endValue.isDouble, case .literal = end {} else if endValue.isDouble {
            throw RenderError.custom("invalid integer")
        }
        return try evaluateRangeValues(startValue: startValue, endValue: endValue)
    }

    internal func evaluateRangeValues(startValue: RuntimeValue, endValue: RuntimeValue) throws -> RuntimeValue {
        // Coerce to numeric: non-numeric strings → 0, nil → 0
        // Check upper-bound presence before converting either value so an
        // absent upper bound keeps its established error precedence.
        let endIsNull = systemPrimary(endValue).isNull
        guard endIsNull || numericValue(endValue) != nil else { return RuntimeValue.array([]) }
        let startInt = try rangeInteger(startValue) ?? 0
        let endInt: Int64
        if endIsNull {
            endInt = 0
        } else {
            guard let integer = try rangeInteger(endValue) else { return RuntimeValue.array([]) }
            endInt = integer
        }

        if startInt > endInt {
            return .range(RuntimeRange(start: startInt, end: endInt))
        }
        let (distance, overflow) = endInt.subtractingReportingOverflow(startInt)
        guard !overflow, distance < budget.limits.loopIterations.liquidInteger else { throw RenderError.custom("Range exceeds iteration limit") }
        return .range(RuntimeRange(start: startInt, end: endInt))
    }

    internal func evaluateTest(expr: LiquidExpression, test: TestOp) throws -> RuntimeValue {
        let value = try evaluateExpression(expr)
        return try evaluateTestValue(exprValue: value, test: test)
    }

    internal func evaluateTestValue(exprValue: RuntimeValue, test: TestOp) throws -> RuntimeValue {
        switch test {
        case .defined:
            return .bool(!(exprValue.isNull) && exprValue.stringValue != "")
        case .undefined:
            return .bool((exprValue.isNull) || exprValue.stringValue == "")
        case .empty:
            return .bool(isEmpty(exprValue))
        case .blank:
            return .bool(isBlank(exprValue))
        case .present:
            return .bool(!isEmpty(exprValue))
        case .number:
            return .bool(exprValue.isDouble)
        case .string:
            return .bool(exprValue.isString)
        case .array:
            return .bool(exprValue.isArray)
        case .boolean:
            return .bool(exprValue.isBool)
        case .object:
            return .bool(exprValue.isRecord || exprValue.isObject)
        case .odd:
            guard let num = exprValue.doubleValue else { return false }
            // Same result as Int(num) % 2 for every value that fits, without trapping.
            return .bool(num.rounded(.towardZero).truncatingRemainder(dividingBy: 2) == 1)
        case .even:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num.rounded(.towardZero).truncatingRemainder(dividingBy: 2) == 0)
        case .positive:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num > 0)
        case .negative:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num < 0)
        case .zero:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num == 0)
        case .iterable:
            return .bool(exprValue.isArray || exprValue.isString)
        case .finite:
            guard let num = exprValue.doubleValue else { return false }
            return .bool(num.isFinite)
        }
    }

    internal func evaluateCall(
        name: InlineString,
        arguments: [CallArgument],
        fast: Bool
    ) throws -> RuntimeValue {
        throw RenderError.custom("Function calls are not part of standard Liquid")
    }
}
