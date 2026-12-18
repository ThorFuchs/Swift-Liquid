// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+Utilities.swift
//  LiquidRenderer
//
//

import Foundation

// Non-finite values can arise inside Shopify's floating-point arithmetic.
// Host-provided and custom-filter values retain their finite admission rules.
internal struct RuntimeNonFinite: Sendable {
    let value: Double
}

extension Renderer {
    // MARK: - Utility Functions

    @inline(__always)
    internal func formatDouble(_ num: Double) -> String {
        if num == floor(num), !num.isInfinite, !num.isNaN {
            // Whole-number doubles: show as "5.0" not "5"
            return String(format: "%.1f", num)
        }
        // Use Swift's default which gives shortest round-trip representation
        let full = String(num)
        if let exponent = full.firstIndex(of: "e"), !full[..<exponent].contains(".") {
            return String(full[..<exponent]) + ".0" + full[exponent...]
        }
        return full
    }

    internal func stringify(_ value: RuntimeValue, escape: Bool? = nil) -> String {
        let value = systemPrimary(value)
        if let escape {
            let stringValue = stringifyUnescapedPreservingSafeHTML(value)
            return escape ? HTMLEscape.escape(stringValue) : stringValue
        }

        if autoEscapeEnabled {
            if let safeHTML = value.safeHTMLValue {
                return safeHTML.value
            }
            return HTMLEscape.escape(stringifyUnescaped(value))
        }

        return stringifyUnescapedPreservingSafeHTML(value)
    }

    @inline(__always)
    internal func stringifyUnescapedPreservingSafeHTML(_ value: RuntimeValue) -> String {
        let value = systemPrimary(value)
        if let safeHTML = value.safeHTMLValue {
            return safeHTML.value
        }
        return stringifyUnescaped(value)
    }

    @inline(__always)
    internal func stringifyUnescaped(_ value: RuntimeValue) -> String {
        let value = systemPrimary(value)
        if hostSequenceContextEnabled, let sequence = value.hostSequenceValue { return sequence.displayName }
        if hostOpaqueContextEnabled, let opaque = value.hostOpaqueValue { return opaque.displayName }
        switch value {
        case .nonFinite(let number):
            if number.value.isNaN { return "NaN" }
            return number.value.sign == .minus ? "-Infinity" : "Infinity"
        case .runtimeSelf: return "Liquid::SelfDrop"
        case .special: return ""
        case .range(let range): return range.description
        case .string(let str):
            return str
        case .number(let num):
            return formatDouble(num)
        case .integer(let num):
            return String(num)
        case .bool(let bool):
            return bool ? "true" : "false"
        case .null:
            return ""
        case .array(let array):
            return joinedStringifiedValues(array, separator: "", escapeElements: false)
        case .record(let dict):
            // Shopify Liquid outputs dictionaries as {"key"=>"value"} format
            if dict.isEmpty { return "{}" }
            let pairs = dict.sorted(by: { $0.key < $1.key })
                .map { "\"\($0.key)\"=>\(stringifyUnescaped($0.value))" }
            return "{\(pairs.joined(separator: ", "))}"
        case .object(let ordered):
            if ordered.isEmpty { return "{}" }
            let pairs = ordered.map { "\"\($0.key)\"=>\(stringifyUnescaped($0.value))" }
            return "{\(pairs.joined(separator: ", "))}"
        default:
            return String(describing: value.legacyBoxed)
        }
    }

    // Output arrays concatenate their elements, while a hash and its nested
    // values use Ruby's inspected representation. Keep this separate from
    // expression coercion and retain cancellation at composite boundaries.
    internal func renderStringify(_ value: RuntimeValue) throws -> String {
        if boxedStringContextEnabled, let box = value.hostStringValue, box.value == nil {
            throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
        }
        if value.isObject || value.isRecord || value.isArray {
            let result = try renderCompositeUnescaped(value)
            return autoEscapeEnabled ? HTMLEscape.escape(result) : result
        }
        return stringify(value)
    }

    private func renderCompositeUnescaped(_ value: RuntimeValue) throws -> String {
        try Task.checkCancellation()
        if boxedStringContextEnabled, let box = value.hostStringValue, box.value == nil {
            throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
        }
        if let array = value.arrayValue {
            var output = ""
            for item in array { output += try renderCompositeUnescaped(item) }
            return output
        }
        if value.isObject || value.isRecord { return try rubyInspect(value) }
        return stringifyUnescaped(value)
    }

    // Ruby Liquid inspects composite values when a string-oriented filter
    // coerces its input. Normal template output keeps its separate array rules.
    internal func rubyInspect(_ value: RuntimeValue) throws -> String {
        try Task.checkCancellation()
        if let string = value.stringValue { return try rubyInspectedString(string) }
        if value.isNull { return "nil" }
        if let array = value.arrayValue {
            var parts: [String] = []
            parts.reserveCapacity(array.count)
            for item in array { parts.append(try rubyInspect(item)) }
            return "[" + parts.joined(separator: ", ") + "]"
        }
        if let object = value.objectValue {
            var parts: [String] = []
            parts.reserveCapacity(object.count)
            for (key, item) in object {
                parts.append(try rubyInspectedString(key) + "=>" + rubyInspect(item))
            }
            return "{" + parts.joined(separator: ", ") + "}"
        }
        if let object = value.recordValue {
            var parts: [String] = []
            parts.reserveCapacity(object.count)
            for key in object.keys.sorted() {
                guard let item = object[key] else { continue }
                parts.append(try rubyInspectedString(key) + "=>" + rubyInspect(item))
            }
            return "{" + parts.joined(separator: ", ") + "}"
        }
        return stringifyUnescaped(value)
    }

    private func rubyInspectedString(_ string: String) throws -> String {
        var result = "\""
        let scalars = string.unicodeScalars
        var position = scalars.startIndex
        var count = 0
        while position < scalars.endIndex {
            if count & 255 == 0 { try Task.checkCancellation() }
            let scalar = scalars[position]
            let next = scalars.index(after: position)
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5c: result += "\\\\"
            case 0x07: result += "\\a"
            case 0x08: result += "\\b"
            case 0x09: result += "\\t"
            case 0x0a: result += "\\n"
            case 0x0b: result += "\\v"
            case 0x0c: result += "\\f"
            case 0x0d: result += "\\r"
            case 0x1b: result += "\\e"
            case 0x23 where next < scalars.endIndex && [0x7b, 0x24, 0x40].contains(scalars[next].value):
                result += "\\#"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator:
                    if scalar.value <= 0xffff {
                        result += String(format: "\\u%04X", scalar.value)
                    } else {
                        result += String(format: "\\u{%X}", scalar.value)
                    }
                default: result.unicodeScalars.append(scalar)
                }
            }
            position = next
            count += 1
        }
        result += "\""
        return result
    }

    internal func joinedStringifiedValues(_ array: [RuntimeValue], separator: String, escapeElements: Bool) -> String {
        guard !array.isEmpty else { return "" }

        var parts: [String] = []
        parts.reserveCapacity(array.count)

        var estimatedCapacity = separator.utf8.count * max(0, array.count - 1)
        for value in array {
            let rendered = escapeElements ? stringify(value) : stringifyUnescaped(value)
            estimatedCapacity += rendered.utf8.count
            parts.append(rendered)
        }

        var result = ""
        result.reserveCapacity(estimatedCapacity)

        for index in parts.indices {
            if index > 0 {
                result += separator
            }
            result += parts[index]
        }

        return result
    }

    @inline(__always)
    internal func integerValue(_ value: RuntimeValue) -> Int64? {
        let value = systemPrimary(value)
        switch value {
        case .integer(let int):
            return int
        case .number(let double):
            return Int64(exactly: double.rounded(.towardZero))
        case .bool:
            return nil
        case .string(let string):
            return Int64(string)
        case .safeHTML(let safeHTML):
            return Int64(safeHTML.value)
        default:
            return nil
        }
    }

    @inline(__always)
    internal func integerValue(double: Double) -> Int64? { Int64(exactly: double.rounded(.towardZero)) }

    @inline(__always)
    internal func numericValue(_ value: RuntimeValue) -> Double? {
        let value = systemPrimary(value)
        switch value {
        case .nonFinite(let number):
            return number.value
        case .number(let double):
            return double
        case .integer(let int):
            return Double(int)
        case .bool:
            return nil
        case .string(let string):
            return coercedNumericString(string)
        case .safeHTML(let safeHTML):
            return Double(safeHTML.value)
        default:
            return nil
        }
    }

    internal func isTruthy(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        switch value {
        case .bool(let bool):
            return bool
        case .null:
            return false
        default:
            return true
        }
    }

    internal func isEqual(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Bool {
        let left = systemPrimary(left)
        let right = systemPrimary(right)
        if boxedStringContextEnabled, let leftArray = left.arrayValue, let rightArray = right.arrayValue,
           (try containsBoxedString(leftArray) || containsBoxedString(rightArray)) {
            return try boxedArrayEqual(leftArray, rightArray)
        }
        if left.isNonFinite || right.isNonFinite {
            if left.isBool || right.isBool { return false }
            guard (left.isNonFinite || left.isDouble || left.isInteger),
                  (right.isNonFinite || right.isDouble || right.isInteger),
                  let l = numericValue(left), let r = numericValue(right) else { return false }
            return l == r
        }
        if let left = left.selfValue, let right = right.selfValue {
            return left.scope === right.scope
        }
        if left.isSelf || right.isSelf { return false }
        if hostOpaqueContextEnabled {
            if let lhs = left.hostOpaqueValue, let rhs = right.hostOpaqueValue { return lhs.identity === rhs.identity }
            if left.isHostOpaque || right.isHostOpaque { return false }
        }
        if hostSequenceContextEnabled {
            if let lhs = left.hostSequenceValue, let rhs = right.hostSequenceValue { return lhs.identity === rhs.identity }
            if left.isHostSequence || right.isHostSequence { return false }
        }
        // Ruby's blank and empty comparison literals are predicates, not
        // values that compare equal to themselves or to each other.
        if left.isSpecial && right.isSpecial { return false }
        if let special = left.specialValue { return special == .blank ? isBlank(right) : isEmpty(right) }
        if let special = right.specialValue { return special == .blank ? isBlank(left) : isEmpty(left) }
        if left.isNull || right.isNull { return left.isNull && right.isNull }
        if let left = RuntimeEqualityKey.make(left), let right = RuntimeEqualityKey.make(right) { return left == right }
        // Implement Liquid equality semantics
        // IMPORTANT: Bool must be checked BEFORE Int/Double because Swift bridges
        // Bool to NSNumber, making true matchable as Int64(1) and false as Int64(0)
        switch (left, right) {
        case (.bool(let l), .bool(let r)):
            return l == r
        case (.bool, _), (_, .bool):
            // Bool compared to non-Bool is always false in Shopify Liquid
            return false
        case (.string(let l), .string(let r)):
            return l.utf8.elementsEqual(r.utf8)
        // Shopify 'empty' keyword (empty string) equals empty arrays and empty dicts
        case (.string(let s), .array(let arr)) where s.isEmpty:
            return arr.isEmpty
        case (.array(let arr), .string(let s)) where s.isEmpty:
            return arr.isEmpty
        case (.string(let s), .record(let dict)) where s.isEmpty:
            return dict.isEmpty
        case (.record(let dict), .string(let s)) where s.isEmpty:
            return dict.isEmpty
        case (.string(let s), .object(let ordered)) where s.isEmpty:
            return ordered.isEmpty
        case (.object(let ordered), .string(let s)) where s.isEmpty:
            return ordered.isEmpty
        case (.integer(let l), .integer(let r)):
            return l == r
        case (.number(let l), .number(let r)):
            return l == r
        case (.integer(let l), .number(let r)):
            return Double(l) == r
        case (.number(let l), .integer(let r)):
            return l == Double(r)
        case (.null, .null):
            return true
        // String compared to number: not equal in Shopify Liquid (different types)
        case (.string, .integer), (.integer, .string):
            return false
        case (.string, .number), (.number, .string):
            return false
        default:
            // Fallback: compare stringified values for same-type comparisons
            return stringify(left) == stringify(right)
        }
    }

    internal func isLess(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) < 0
    }

    internal func isLessEqual(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) <= 0
    }

    internal func isGreater(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) > 0
    }

    internal func isGreaterEqual(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) >= 0
    }

    private func hasOrdering(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        if value.isBool { return false }
        if let value = value.nonFiniteValue { return !value.value.isNaN }
        return value.isInteger || value.isDouble || value.isString
    }

    // Returns nil for non-finite values, whose existing ordering remains in
    // compareValues. Int64.min is an exact power of two in binary floating point;
    // its negation is the exclusive upper boundary, unlike Double(Int64.max).
    internal func compareInteger(_ integer: Int64, toFiniteDouble floating: Double) -> Int? {
        guard floating.isFinite else { return nil }
        let upperBound = -Double(Int64.min)
        if floating >= upperBound { return -1 }
        if floating < -upperBound { return 1 }
        let truncated = floating.rounded(.towardZero)
        guard let integral = Int64(exactly: truncated) else { return nil }
        if integer < integral { return -1 }
        if integer > integral { return 1 }
        if floating > truncated { return -1 }
        if floating < truncated { return 1 }
        return 0
    }

    internal func compareValues(_ left: RuntimeValue, _ right: RuntimeValue) throws -> Int {
        let left = systemPrimary(left); let right = systemPrimary(right)
        if let left = left.int64Value, let right = right.int64Value {
            return left == right ? 0 : (left < right ? -1 : 1)
        }
        // Preserve exact Int identity: Foundation's NSNumber bridging can make
        // an object castable to both numeric types (and even Bool).
        if left.isInteger, right.isDouble,
           let integer = left.int64Value, let floating = right.doubleValue,
           let comparison = compareInteger(integer, toFiniteDouble: floating) {
            return comparison
        }
        if left.isDouble, right.isInteger,
           let floating = left.doubleValue, let integer = right.int64Value,
           let comparison = compareInteger(integer, toFiniteDouble: floating) {
            return -comparison
        }
        // Both numeric (Int or Double, but NOT String coerced to number)
        let leftIsNumeric = left.isInteger || left.isDouble || left.isNonFinite
        let rightIsNumeric = right.isInteger || right.isDouble || right.isNonFinite

        if leftIsNumeric && rightIsNumeric {
            let l = numericValue(left) ?? 0
            let r = numericValue(right) ?? 0
            if l < r { return -1 }
            if l > r { return 1 }
            return 0
        }

        // Both strings
        if let l = left.stringValue, let r = right.stringValue {
            return l.utf8.elementsEqual(r.utf8) ? 0 : (l.utf8.lexicographicallyPrecedes(r.utf8) ? -1 : 1)
        }

        // NSNull comparisons
        if left.isNull && right.isNull { return 0 }
        if left.isNull || right.isNull {
            throw RenderError.typeError(expected: "comparable types", actual: "nil vs \((left.isNull ? right : left).legacyTypeName)", operation: "comparison")
        }

        if leftIsNumeric, right.isString {
            throw RenderError.custom("comparison of \(left.isInteger ? "Integer" : "Float") with String failed")
        }
        if left.isString, rightIsNumeric {
            throw RenderError.custom("comparison of String with \(stringify(right)) failed")
        }
        // Incompatible types — error (Shopify behavior)
        throw RenderError.typeError(expected: "comparable types", actual: "\(left.legacyTypeName) vs \(right.legacyTypeName)", operation: "comparison")
    }

    @inline(__always)
    internal func isFloatLike(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        if value.isNonFinite { return true }
        if value.isDouble { return true }
        if let str = value.stringValue { return str.contains(".") && Double(str)?.isFinite == true }
        return false
    }

    // MARK: - Dictionary Helpers (OrderedDictionary support)

    @inline(__always)
    internal func orderedDictPairs(_ value: RuntimeValue) -> [(key: String, value: RuntimeValue)]? {
        let value = systemPrimary(value)
        if let ordered = value.objectValue {
            return ordered.map { (key: $0.key, value: $0.value) }
        }
        if let dict = value.recordValue {
            return dict.sorted(by: { $0.key < $1.key })
        }
        return nil
    }

    @inline(__always)
    internal func dictValue(_ value: RuntimeValue, forKey key: String) -> RuntimeValue? {
        let value = systemPrimary(value)
        if let ordered = value.objectValue {
            return ordered[key]
        }
        if let dict = value.recordValue {
            return dict[key]
        }
        return nil
    }

    @inline(__always)
    internal func isDictLike(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        return value.isRecord || value.isObject
    }

    @inline(__always)
    internal func dictCount(_ value: RuntimeValue) -> Int? {
        let value = systemPrimary(value)
        if let ordered = value.objectValue {
            return ordered.count
        }
        if let dict = value.recordValue {
            return dict.count
        }
        return nil
    }

    // Liquid converts floats to decimal before arithmetic, then converts the
    // result back to Float. Fall back to the existing binary path when the
    // finite Foundation decimal domain cannot represent an operand or result.
    internal enum DecimalOperation { case add, subtract, multiply, modulo }
    private static let decimalMinimumExponent = -128

    internal func decimalArithmetic(_ left: RuntimeValue, _ right: RuntimeValue, operation: DecimalOperation, binaryResult: Double) -> Double? {
        if operation != .modulo,
           let l = ExactDecimal(liquidOperand: systemPrimary(left), numericValue: numericValue),
           let r = ExactDecimal(liquidOperand: systemPrimary(right), numericValue: numericValue),
           let exact = operation == .multiply ? l.multiplied(by: r) : l.added(to: r, negatingOther: operation == .subtract),
           let number = exact.nearestDouble {
            // Same result as the Foundation Decimal route below: both compute
            // the exact decimal result and round it once to the nearest Double.
            if number == 0 && binaryResult == 0 { return binaryResult }
            return number
        }
        return foundationDecimalArithmetic(left, right, operation: operation, binaryResult: binaryResult)
    }

    internal func foundationDecimalArithmetic(_ left: RuntimeValue, _ right: RuntimeValue, operation: DecimalOperation, binaryResult: Double) -> Double? {
        func operand(_ value: RuntimeValue) -> Decimal? {
            let primary = systemPrimary(value)
            let text: String
            if let integer = primary.int64Value { text = String(integer) }
            else {
                let number = numericValue(primary) ?? 0
                guard number.isFinite else { return nil }
                text = String(number)
            }
            guard let decimal = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            if let floating = primary.doubleValue,
               Double(NSDecimalNumber(decimal: decimal).stringValue) != floating { return nil }
            return decimal
        }
        guard var l = operand(left), var r = operand(right) else { return nil }
        // swift-corelibs Foundation traps (SIGILL) when a product's exponent
        // falls below Decimal's range instead of reporting underflow, so
        // stay on the binary path for such products.
        guard operation != .multiply || l.exponent + r.exponent >= Self.decimalMinimumExponent else { return nil }
        var result = Decimal.zero
        let status: Decimal.CalculationError
        switch operation {
        case .add: status = NSDecimalAdd(&result, &l, &r, .plain)
        case .subtract: status = NSDecimalSubtract(&result, &l, &r, .plain)
        case .multiply: status = NSDecimalMultiply(&result, &l, &r, .plain)
        case .modulo:
            guard r != .zero else { return nil }
            var quotient = Decimal.zero
            let division = NSDecimalDivide(&quotient, &l, &r, .down)
            guard division == .noError || division == .lossOfPrecision else { return nil }
            var whole = Decimal.zero
            NSDecimalRound(&whole, &quotient, 0, .down)
            var product = Decimal.zero
            guard whole.exponent + r.exponent >= Self.decimalMinimumExponent,
                  NSDecimalMultiply(&product, &whole, &r, .plain) == .noError else { return nil }
            status = NSDecimalSubtract(&result, &l, &product, .plain)
        }
        guard status == .noError else { return nil }
        // NSDecimalNumber.doubleValue can round a decimal to the wrong adjacent
        // Double. Swift's decimal parser preserves the nearest representable one.
        guard let number = Double(NSDecimalNumber(decimal: result).stringValue) else { return nil }
        // Decimal does not reliably retain the IEEE sign of zero.
        if number == 0 && binaryResult == 0 { return binaryResult }
        return number.isFinite ? number : nil
    }

    internal func add(_ left: RuntimeValue, _ right: RuntimeValue) throws -> RuntimeValue {
        if let l = left.int64Value, let r = right.int64Value {
            let (result, overflow) = l.addingReportingOverflow(r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return .integer(result)
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l + r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .add, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try .integer(checkedInteger(result)) }
        return .number(result)
    }

    internal func subtract(_ left: RuntimeValue, _ right: RuntimeValue) throws -> RuntimeValue {
        if let l = left.int64Value, let r = right.int64Value {
            let (result, overflow) = l.subtractingReportingOverflow(r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return .integer(result)
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l - r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .subtract, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try .integer(checkedInteger(result)) }
        return .number(result)
    }

    internal func multiply(_ left: RuntimeValue, _ right: RuntimeValue) throws -> RuntimeValue {
        if let l = left.int64Value, let r = right.int64Value {
            let (result, overflow) = l.multipliedReportingOverflow(by: r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return .integer(result)
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l * r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .multiply, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try .integer(checkedInteger(result)) }
        return .number(result)
    }

    internal func divide(_ left: RuntimeValue, _ right: RuntimeValue) throws -> RuntimeValue {
        // Integer division when both operands are integers (Shopify behavior: 5/3=1)
        if let l = left.int64Value, let r = right.int64Value {
            guard r != 0 else { throw RenderError.divisionByZero() }
            guard !(l == Int64.min && r == -1) else { throw LiquidError.invalidValue("Integer overflow") }
            let quotient = l / r
            let remainder = l % r
            return remainder != 0 && ((l < 0) != (r < 0)) ? .integer(quotient - 1) : .integer(quotient)
        }
        // Float division if either operand is actually a Double or float-like string
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        guard r != 0 else {
            if hasFloat { return .nonFinite(RuntimeNonFinite(value: l / r)) }
            throw RenderError.divisionByZero()
        }
        let result = l / r
        // If neither input was a float, return Int (string coercion case)
        if !hasFloat, result == result.rounded(.towardZero) {
            return try .integer(checkedInteger(result))
        }
        return .number(result)
    }

    internal func modulo(_ left: RuntimeValue, _ right: RuntimeValue) throws -> RuntimeValue {
        if let l = left.int64Value, let r = right.int64Value {
            guard r != 0 else { throw RenderError.divisionByZero() }
            if l == Int64.min && r == -1 { return .integer(Int64(0)) }
            let remainder = l % r
            return remainder != 0 && ((remainder < 0) != (r < 0)) ? .integer(remainder + r) : .integer(remainder)
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        guard r != 0 else {
            throw RenderError.divisionByZero()
        }
        let remainder = l.truncatingRemainder(dividingBy: r)
        let binaryResult = remainder != 0 && ((remainder < 0) != (r < 0)) ? remainder + r : remainder
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .modulo, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) {
            return try .integer(checkedInteger(result))
        }
        return .number(result)
    }

    // MARK: - Split Filter (shared implementation)

    internal func applySplitFilter(_ value: RuntimeValue, separator: RuntimeValue) -> RuntimeValue {
        let str = stringify(value)
        if separator.isNull {
            return str.isEmpty ? RuntimeValue.array([]) : .array(str.unicodeScalars.map { .string(String($0)) })
        }
        let sep = stringify(separator)
        if sep.isEmpty {
            return str.isEmpty ? RuntimeValue.array([]) : .array(str.unicodeScalars.map { .string(String($0)) })
        }
        // Ruby's split(" ") splits on ANY whitespace run
        if sep == " " {
            let parts = str.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            return .array(parts.map { .string(String($0)) })
        }
        // Ruby removes trailing empty fields while retaining leading and interior fields.
        var parts = str.components(separatedBy: sep)
        while parts.last?.isEmpty == true { parts.removeLast() }
        return .array(parts.map(RuntimeValue.string))
    }

    // Ruby arrays dispatch equality to each left-hand element. A boxed
    // string can compare equal to a plain string even though the reverse
    // comparison does not, so a symmetric hash key is insufficient here.
    private func containsBoxedString(_ array: [RuntimeValue]) throws -> Bool {
        for value in array {
            try budget.step()
            if value.isHostString { return true }
            if let child = value.arrayValue, try containsBoxedString(child) { return true }
        }
        return false
    }

    private func boxedArrayEqual(_ left: [RuntimeValue], _ right: [RuntimeValue]) throws -> Bool {
        guard left.count == right.count else { return false }
        for (lhs, rhs) in zip(left, right) {
            try budget.step()
            if let boxed = lhs.hostStringValue {
                if let other = rhs.hostStringValue {
                    if boxed.identity === other.identity { continue }
                    guard let leftText = boxed.value, let rightText = other.value,
                          leftText.utf8.elementsEqual(rightText.utf8) else { return false }
                    continue
                }
                guard let leftText = boxed.value else { return false }
                let rightText: String
                if rhs.isArray || rhs.isObject || rhs.isRecord {
                    rightText = try rubyInspect(rhs)
                } else {
                    rightText = stringifyUnescapedPreservingSafeHTML(rhs)
                }
                if !leftText.utf8.elementsEqual(rightText.utf8) { return false }
            } else if rhs.isHostString {
                return false
            } else if let leftChild = lhs.arrayValue {
                guard let rightChild = rhs.arrayValue, try boxedArrayEqual(leftChild, rightChild) else { return false }
            } else {
                if rhs.isArray { return false }
                if try !isEqual(lhs, rhs) { return false }
            }
        }
        return true
    }

    internal func contains(_ haystack: RuntimeValue, _ needle: RuntimeValue) throws -> Bool {
        let haystack = systemPrimary(haystack); let needle = systemPrimary(needle)
        // Shopify: contains with false/nil/undefined needle always returns false
        if needle.isBool || needle.isNull { return false }
        if let s = needle.stringValue, s.isEmpty { return false }  // undefined var

        if let str = haystack.stringValue {
            return literalContains(str, stringify(needle))
        }
        if hostSequenceContextEnabled, let sequence = haystack.hostSequenceValue {
            return try sequence.values.contains { try isEqual($0, needle) }
        }
        if let array = haystack.arrayValue {
            return try array.contains { try isEqual($0, needle) }
        }
        return false
    }

    internal func getSize(_ value: RuntimeValue) -> Int64 {
        let value = systemPrimary(value)
        return runtimeValueSize(value) ?? dictCount(value)?.liquidInteger ?? 0
    }


    internal func getFirst(_ value: RuntimeValue) -> RuntimeValue {
        let value = systemPrimary(value)
        if let string = value.stringValue { return .string(string.unicodeScalars.first.map(String.init) ?? "") }
        if let array = value.arrayValue, !array.isEmpty {
            return array[0]
        }
        if let pairs = orderedDictPairs(value), let first = pairs.first {
            return .array([.string(first.key), first.value])
        }
        return .null
    }

    internal func getLast(_ value: RuntimeValue) -> RuntimeValue {
        let value = systemPrimary(value)
        if let string = value.stringValue { return .string(string.unicodeScalars.last.map(String.init) ?? "") }
        if let array = value.arrayValue, !array.isEmpty {
            return array[array.count - 1]
        }
        return ""
    }

    internal func isNilOrEmpty(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        if hostOpaqueContextEnabled, value.isHostOpaque { return false }
        switch value {
        case .null:
            return true
        case .string(let str):
            return str.isEmpty
        case .array(let array):
            return array.isEmpty
        case .record(let dict):
            return dict.isEmpty
        case .object(let object):
            return object.isEmpty
        case .bool(let bool):
            return !bool
        default:
            // Check for empty string representation
            let str = stringify(value)
            return str.isEmpty || str == "\"\""
        }
    }

    internal func isEmpty(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        switch value {
        case .string(let string): return string.isEmpty
        case .array(let array): return array.isEmpty
        case .object(let object): return object.isEmpty
        case .record(let object): return object.isEmpty
        default: return false
        }
    }

    internal func isBlank(_ value: RuntimeValue) -> Bool {
        let value = systemPrimary(value)
        if let boolean = value.boolValue { return !boolean }
        if value.isNull { return true }
        if let string = value.stringValue { return string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return isEmpty(value)
    }

    internal func joinSeparator(_ value: RuntimeValue) throws -> String {
        let value = systemPrimary(value)
        if value.isObject || value.isRecord || value.isArray { return try rubyInspect(value) }
        return stringify(value)
    }

    internal func joinArray(_ value: RuntimeValue, separator: String) throws -> String {
        guard let array = value.arrayValue else { return try renderStringify(value) }
        // Flatten nested arrays before joining (Shopify behavior).
        let flat = flattenArray(array)
        var parts: [String] = []
        parts.reserveCapacity(flat.count)
        for item in flat { parts.append(try renderStringify(item)) }
        return parts.joined(separator: separator)
    }

    internal func compareForSort(_ a: RuntimeValue, _ b: RuntimeValue) -> Bool {
        let a = systemPrimary(a); let b = systemPrimary(b)
        // Keep native integers exact instead of rounding through Double.
        if a.isInteger, b.isInteger,
           let left = a.int64Value, let right = b.int64Value { return left < right }
        if a.isInteger, b.isDouble,
           let left = a.int64Value, let right = b.doubleValue,
           let order = compareInteger(left, toFiniteDouble: right) { return order < 0 }
        if a.isDouble, b.isInteger,
           let left = a.doubleValue, let right = b.int64Value,
           let order = compareInteger(right, toFiniteDouble: left) { return order > 0 }
        // Other admitted numeric representations keep their existing behavior.
        if let na = numericValue(a), let nb = numericValue(b),
           (a.isInteger || a.isDouble), (b.isInteger || b.isDouble) {
            return na < nb
        }
        return stringify(a) < stringify(b)
    }

    internal func compareForSortNatural(_ a: RuntimeValue, _ b: RuntimeValue) throws -> Bool {
        let a = systemPrimary(a); let b = systemPrimary(b)
        if a.isNull { return false }
        if b.isNull { return true }
        func sortString(_ value: RuntimeValue) throws -> String {
            if value.isObject || value.isRecord || value.isArray { return try rubyInspect(value) }
            return stringifyUnescaped(value)
        }
        return try sortString(a).lowercased() < sortString(b).lowercased()
    }

    internal func flattenArray(_ array: [RuntimeValue]) -> [RuntimeValue] {
        var result: [RuntimeValue] = []
        for item in array {
            if let nested = systemPrimary(item).arrayValue {
                result.append(contentsOf: flattenArray(nested))
            } else {
                result.append(item)
            }
        }
        return result
    }

    internal func reverseValue(_ value: RuntimeValue) -> RuntimeValue {
        let value = systemPrimary(value)
        if let array = value.arrayValue {
            return .array(Array(array.reversed()))
        }
        return value
    }

    internal func sortValue(_ value: RuntimeValue) -> RuntimeValue {
        let value = systemPrimary(value)
        if let array = value.arrayValue {
            return .array(array.sorted { compareForSort($0, $1) })
        }
        return value
    }

    internal func roundNumber(_ value: RuntimeValue, precision: Int) -> RuntimeValue {
        if value.isBool { return .integer(Int64(0)) }
        let num: Double
        switch value {
        case .number(let d): num = d
        case .integer(let i): if precision >= 0 { return .integer(i) } else { num = Double(i) }
        default:
            guard let n = numericValue(value) else { return .integer(Int64(0)) }
            num = n
        }
        let result = roundedDouble(num, precision: precision)
        if precision <= 0, let integer = Int64(exactly: result) { return .integer(integer) }
        return .number(result)
    }

    @inline(__always)
    internal func renderRoundedValueFast(_ value: RuntimeValue, precision: Int) -> String {
        if value.isBool { return "0" }
        switch value {
        case .number(let num):
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        case .integer(let num):
            return precision >= 0
                ? String(num)
                : stringifyRoundedDouble(roundedDouble(Double(num), precision: precision))
        case .string(let string):
            guard let num = Double(string) else {
                return stringify(.string(string))
            }
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        case .safeHTML(let safeHTML):
            guard let num = Double(safeHTML.value) else {
                return stringify(.safeHTML(safeHTML))
            }
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        default:
            let roundedValue = roundNumber(value, precision: precision)
            return stringify(roundedValue)
        }
    }


    @inline(__always)
    internal func stringifyRoundedDouble(_ value: Double) -> String {
        value == floor(value) ? String(Int(value)) : String(value)
    }

    @inline(__always)
    internal func roundedDouble(_ num: Double, precision: Int) -> Double {
        let multiplier: Double
        switch precision {
        case 0:
            return num.rounded()
        case 1:
            multiplier = 10
        case 2:
            multiplier = 100
        case 3:
            multiplier = 1_000
        case 4:
            multiplier = 10_000
        default:
            multiplier = pow(10.0, Double(precision))
        }
        return (num * multiplier).rounded() / multiplier
    }

    internal func getProperty(from object: RuntimeValue, key: String) -> RuntimeValue? {
        let object = systemPrimary(object)
        // This is a simplified implementation
        // In a full implementation, you'd use Mirror or KVC
        if let val = dictValue(object, forKey: key) { return val }
        if isDictLike(object) { return nil }
        return nil
    }
}

internal func checkedInteger(_ value: Double) throws -> Int64 {
    guard let integer = Int64(exactly: value.rounded(.towardZero)) else { throw LiquidError.invalidValue("Number exceeds integer range") }
    return integer
}

internal func coercedNumericString(_ text: String) -> Double? {
    if text.contains("."), let number = Double(text), number.isFinite { return number }
    let scalars = text.unicodeScalars.drop(while: { [9, 10, 11, 12, 13, 32].contains($0.value) })
    var prefix = ""
    var position = 0
    for scalar in scalars {
        if position == 0 && (scalar == "+" || scalar == "-") { prefix.unicodeScalars.append(scalar) }
        else if (48...57).contains(scalar.value) { prefix.unicodeScalars.append(scalar) }
        else { break }
        position += 1
    }
    return Double(prefix) ?? 0
}
