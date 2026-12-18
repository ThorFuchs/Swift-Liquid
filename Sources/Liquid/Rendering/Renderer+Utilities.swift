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

    internal func stringify(_ value: Any, escape: Bool? = nil) -> String {
        let value = systemPrimary(value)
        if let escape {
            let stringValue = stringifyUnescapedPreservingSafeHTML(value)
            return escape ? HTMLEscape.escape(stringValue) : stringValue
        }

        if autoEscapeEnabled {
            if let safeHTML = value as? SafeHTML {
                return safeHTML.value
            }
            return HTMLEscape.escape(stringifyUnescaped(value))
        }

        return stringifyUnescapedPreservingSafeHTML(value)
    }

    @inline(__always)
    internal func stringifyUnescapedPreservingSafeHTML(_ value: Any) -> String {
        let value = systemPrimary(value)
        if let safeHTML = value as? SafeHTML {
            return safeHTML.value
        }
        return stringifyUnescaped(value)
    }

    @inline(__always)
    internal func stringifyUnescaped(_ value: Any) -> String {
        let value = systemPrimary(value)
        if hostSequenceContextEnabled, let sequence = value as? RuntimeHostSequence { return sequence.displayName }
        if hostOpaqueContextEnabled, let opaque = value as? RuntimeHostOpaque { return opaque.displayName }
        switch value {
        case let number as RuntimeNonFinite:
            if number.value.isNaN { return "NaN" }
            return number.value.sign == .minus ? "-Infinity" : "Infinity"
        case is RuntimeSelf: return "Liquid::SelfDrop"
        case is LiquidSpecialValue: return ""
        case let range as RuntimeRange: return range.description
        case let str as String:
            return str
        case let inline as InlineString:
            return inline.string
        case let num as Double:
            return formatDouble(num)
        case let num as Int64:
            return String(num)
        case let bool as Bool:
            return bool ? "true" : "false"
        case let number as NSNumber:
            return number.doubleValue == floor(number.doubleValue)
                ? String(number.intValue)
                : String(number.doubleValue)
        case is NSNull:
            return ""
        case let array as [Any]:
            return joinedStringifiedValues(array, separator: "", escapeElements: false)
        case let dict as [String: Any]:
            // Shopify Liquid outputs dictionaries as {"key"=>"value"} format
            if dict.isEmpty { return "{}" }
            let pairs = dict.sorted(by: { $0.key < $1.key })
                .map { "\"\($0.key)\"=>\(stringifyUnescaped($0.value))" }
            return "{\(pairs.joined(separator: ", "))}"
        case let ordered as RuntimeObject:
            if ordered.isEmpty { return "{}" }
            let pairs = ordered.map { "\"\($0.key)\"=>\(stringifyUnescaped($0.value))" }
            return "{\(pairs.joined(separator: ", "))}"
        default:
            return String(describing: value)
        }
    }

    // Output arrays concatenate their elements, while a hash and its nested
    // values use Ruby's inspected representation. Keep this separate from
    // expression coercion and retain cancellation at composite boundaries.
    internal func renderStringify(_ value: Any) throws -> String {
        if boxedStringContextEnabled, let box = value as? RuntimeHostString, box.value == nil {
            throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
        }
        if value is RuntimeObject || value is [String: Any] || value is [Any] {
            let result = try renderCompositeUnescaped(value)
            return autoEscapeEnabled ? HTMLEscape.escape(result) : result
        }
        return stringify(value)
    }

    private func renderCompositeUnescaped(_ value: Any) throws -> String {
        try Task.checkCancellation()
        if boxedStringContextEnabled, let box = value as? RuntimeHostString, box.value == nil {
            throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
        }
        if let array = value as? [Any] {
            var output = ""
            for item in array { output += try renderCompositeUnescaped(item) }
            return output
        }
        if value is RuntimeObject || value is [String: Any] { return try rubyInspect(value) }
        return stringifyUnescaped(value)
    }

    // Ruby Liquid inspects composite values when a string-oriented filter
    // coerces its input. Normal template output keeps its separate array rules.
    internal func rubyInspect(_ value: Any) throws -> String {
        try Task.checkCancellation()
        if let string = value as? String { return try rubyInspectedString(string) }
        if let string = value as? InlineString { return try rubyInspectedString(string.string) }
        if value is NSNull { return "nil" }
        if let array = value as? [Any] {
            var parts: [String] = []
            parts.reserveCapacity(array.count)
            for item in array { parts.append(try rubyInspect(item)) }
            return "[" + parts.joined(separator: ", ") + "]"
        }
        if let object = value as? RuntimeObject {
            var parts: [String] = []
            parts.reserveCapacity(object.count)
            for (key, item) in object {
                parts.append(try rubyInspectedString(key) + "=>" + rubyInspect(item))
            }
            return "{" + parts.joined(separator: ", ") + "}"
        }
        if let object = value as? [String: Any] {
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

    internal func joinedStringifiedValues(_ array: [Any], separator: String, escapeElements: Bool) -> String {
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
    internal func integerValue(_ value: Any) -> Int64? {
        let value = systemPrimary(value)
        switch value {
        case let int as Int64:
            return int
        case let double as Double:
            return Int64(exactly: double.rounded(.towardZero))
        case is Bool:
            return nil
        case let string as String:
            return Int64(string)
        case let inline as InlineString:
            return Int64(inline.string)
        case let safeHTML as SafeHTML:
            return Int64(safeHTML.value)
        case let number as NSNumber:
            return number.int64Value
        default:
            return nil
        }
    }

    @inline(__always)
    internal func numericValue(_ value: Any) -> Double? {
        let value = systemPrimary(value)
        switch value {
        case let number as RuntimeNonFinite:
            return number.value
        case let double as Double:
            return double
        case let int as Int64:
            return Double(int)
        case is Bool:
            return nil
        case let string as String:
            return coercedNumericString(string)
        case let inline as InlineString:
            return coercedNumericString(inline.string)
        case let safeHTML as SafeHTML:
            return Double(safeHTML.value)
        case let number as NSNumber:
            return number.doubleValue
        default:
            return nil
        }
    }

    internal func isTruthy(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        switch value {
        case let bool as Bool:
            return bool
        case is NSNull:
            return false
        default:
            return true
        }
    }

    internal func isEqual(_ left: Any, _ right: Any) throws -> Bool {
        let left = systemPrimary(left)
        let right = systemPrimary(right)
        if boxedStringContextEnabled, let leftArray = left as? [Any], let rightArray = right as? [Any],
           (try containsBoxedString(leftArray) || containsBoxedString(rightArray)) {
            return try boxedArrayEqual(leftArray, rightArray)
        }
        if left is RuntimeNonFinite || right is RuntimeNonFinite {
            if left is Bool || right is Bool { return false }
            guard (left is RuntimeNonFinite || left is Double || left is Int64),
                  (right is RuntimeNonFinite || right is Double || right is Int64),
                  let l = numericValue(left), let r = numericValue(right) else { return false }
            return l == r
        }
        if let left = left as? RuntimeSelf, let right = right as? RuntimeSelf {
            return left.scope === right.scope
        }
        if left is RuntimeSelf || right is RuntimeSelf { return false }
        if hostOpaqueContextEnabled {
            if let lhs = left as? RuntimeHostOpaque, let rhs = right as? RuntimeHostOpaque { return lhs.identity === rhs.identity }
            if left is RuntimeHostOpaque || right is RuntimeHostOpaque { return false }
        }
        if hostSequenceContextEnabled {
            if let lhs = left as? RuntimeHostSequence, let rhs = right as? RuntimeHostSequence { return lhs.identity === rhs.identity }
            if left is RuntimeHostSequence || right is RuntimeHostSequence { return false }
        }
        // Ruby's blank and empty comparison literals are predicates, not
        // values that compare equal to themselves or to each other.
        if left is LiquidSpecialValue && right is LiquidSpecialValue { return false }
        if let special = left as? LiquidSpecialValue { return special == .blank ? isBlank(right) : isEmpty(right) }
        if let special = right as? LiquidSpecialValue { return special == .blank ? isBlank(left) : isEmpty(left) }
        if left is NSNull || right is NSNull { return left is NSNull && right is NSNull }
        if let left = RuntimeEqualityKey.make(left), let right = RuntimeEqualityKey.make(right) { return left == right }
        // Implement Liquid equality semantics
        // IMPORTANT: Bool must be checked BEFORE Int/Double because Swift bridges
        // Bool to NSNumber, making true matchable as Int64(1) and false as Int64(0)
        switch (left, right) {
        case (let l as Bool, let r as Bool):
            return l == r
        case (is Bool, _), (_, is Bool):
            // Bool compared to non-Bool is always false in Shopify Liquid
            return false
        case (let l as String, let r as String):
            return l.utf8.elementsEqual(r.utf8)
        // Shopify 'empty' keyword (empty string) equals empty arrays and empty dicts
        case (let s as String, let arr as [Any]) where s.isEmpty:
            return arr.isEmpty
        case (let arr as [Any], let s as String) where s.isEmpty:
            return arr.isEmpty
        case (let s as String, let dict as [String: Any]) where s.isEmpty:
            return dict.isEmpty
        case (let dict as [String: Any], let s as String) where s.isEmpty:
            return dict.isEmpty
        case (let s as String, let ordered as RuntimeObject) where s.isEmpty:
            return ordered.isEmpty
        case (let ordered as RuntimeObject, let s as String) where s.isEmpty:
            return ordered.isEmpty
        case (let l as Int64, let r as Int64):
            return l == r
        case (let l as Double, let r as Double):
            return l == r
        case (let l as Int64, let r as Double):
            return Double(l) == r
        case (let l as Double, let r as Int64):
            return l == Double(r)
        case (is NSNull, is NSNull):
            return true
        // Handle NSNumber types
        case (let l as NSNumber, let r as NSNumber):
            return l == r
        case (let l as NSNumber, let r as Int64):
            return l.intValue == r
        case (let l as Int64, let r as NSNumber):
            return l == r.intValue
        case (let l as NSNumber, let r as Double):
            return l.doubleValue == r
        case (let l as Double, let r as NSNumber):
            return l == r.doubleValue
        // String compared to number: not equal in Shopify Liquid (different types)
        case (is String, is Int64), (is Int64, is String):
            return false
        case (is String, is Double), (is Double, is String):
            return false
        default:
            // Fallback: compare stringified values for same-type comparisons
            return stringify(left) == stringify(right)
        }
    }

    internal func isLess(_ left: Any, _ right: Any) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) < 0
    }

    internal func isLessEqual(_ left: Any, _ right: Any) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) <= 0
    }

    internal func isGreater(_ left: Any, _ right: Any) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) > 0
    }

    internal func isGreaterEqual(_ left: Any, _ right: Any) throws -> Bool {
        if !hasOrdering(left) || !hasOrdering(right) { return false }
        return try compareValues(left, right) >= 0
    }

    private func hasOrdering(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        if value is Bool { return false }
        if let value = value as? RuntimeNonFinite { return !value.value.isNaN }
        return value is Int64 || value is Double || value is String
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

    internal func compareValues(_ left: Any, _ right: Any) throws -> Int {
        let left = systemPrimary(left); let right = systemPrimary(right)
        if let left = left as? Int64, let right = right as? Int64 {
            return left == right ? 0 : (left < right ? -1 : 1)
        }
        // Preserve exact Int identity: Foundation's NSNumber bridging can make
        // an object castable to both numeric types (and even Bool).
        if type(of: left) == Int64.self, type(of: right) == Double.self,
           let integer = left as? Int64, let floating = right as? Double,
           let comparison = compareInteger(integer, toFiniteDouble: floating) {
            return comparison
        }
        if type(of: left) == Double.self, type(of: right) == Int64.self,
           let floating = left as? Double, let integer = right as? Int64,
           let comparison = compareInteger(integer, toFiniteDouble: floating) {
            return -comparison
        }
        // Both numeric (Int or Double, but NOT String coerced to number)
        let leftIsNumeric = left is Int64 || left is Double || left is RuntimeNonFinite
        let rightIsNumeric = right is Int64 || right is Double || right is RuntimeNonFinite

        if leftIsNumeric && rightIsNumeric {
            let l = numericValue(left) ?? 0
            let r = numericValue(right) ?? 0
            if l < r { return -1 }
            if l > r { return 1 }
            return 0
        }

        // Both strings
        if let l = left as? String, let r = right as? String {
            return l.utf8.elementsEqual(r.utf8) ? 0 : (l.utf8.lexicographicallyPrecedes(r.utf8) ? -1 : 1)
        }

        // NSNull comparisons
        if left is NSNull && right is NSNull { return 0 }
        if left is NSNull || right is NSNull {
            throw RenderError.typeError(expected: "comparable types", actual: "nil vs \(type(of: left is NSNull ? right : left))", operation: "comparison")
        }

        if leftIsNumeric, right is String {
            throw RenderError.custom("comparison of \(left is Int64 ? "Integer" : "Float") with String failed")
        }
        if left is String, rightIsNumeric {
            throw RenderError.custom("comparison of String with \(stringify(right)) failed")
        }
        // Incompatible types — error (Shopify behavior)
        throw RenderError.typeError(expected: "comparable types", actual: "\(type(of: left)) vs \(type(of: right))", operation: "comparison")
    }

    @inline(__always)
    internal func isFloatLike(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        if value is RuntimeNonFinite { return true }
        if value is Double { return true }
        if let str = value as? String { return str.contains(".") && Double(str)?.isFinite == true }
        if let inline = value as? InlineString { return inline.string.contains(".") && Double(inline.string)?.isFinite == true }
        return false
    }

    // MARK: - Dictionary Helpers (OrderedDictionary support)

    @inline(__always)
    internal func orderedDictPairs(_ value: Any) -> [(key: String, value: Any)]? {
        let value = systemPrimary(value)
        if let ordered = value as? RuntimeObject {
            return ordered.map { (key: $0.key, value: $0.value) }
        }
        if let dict = value as? [String: Any] {
            return dict.sorted(by: { $0.key < $1.key })
        }
        return nil
    }

    @inline(__always)
    internal func dictValue(_ value: Any, forKey key: String) -> Any? {
        let value = systemPrimary(value)
        if let ordered = value as? RuntimeObject {
            return ordered[key]
        }
        if let dict = value as? [String: Any] {
            return dict[key]
        }
        return nil
    }

    @inline(__always)
    internal func isDictLike(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        return value is [String: Any] || value is RuntimeObject
    }

    @inline(__always)
    internal func dictCount(_ value: Any) -> Int? {
        let value = systemPrimary(value)
        if let ordered = value as? RuntimeObject {
            return ordered.count
        }
        if let dict = value as? [String: Any] {
            return dict.count
        }
        return nil
    }

    // Liquid converts floats to decimal before arithmetic, then converts the
    // result back to Float. Fall back to the existing binary path when the
    // finite Foundation decimal domain cannot represent an operand or result.
    internal enum DecimalOperation { case add, subtract, multiply, modulo }
    private static let decimalMinimumExponent = -128

    internal func decimalArithmetic(_ left: Any, _ right: Any, operation: DecimalOperation, binaryResult: Double) -> Double? {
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

    internal func foundationDecimalArithmetic(_ left: Any, _ right: Any, operation: DecimalOperation, binaryResult: Double) -> Double? {
        func operand(_ value: Any) -> Decimal? {
            let primary = systemPrimary(value)
            let text: String
            if let integer = primary as? Int64 { text = String(integer) }
            else {
                let number = numericValue(primary) ?? 0
                guard number.isFinite else { return nil }
                text = String(number)
            }
            guard let decimal = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            if let floating = primary as? Double,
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

    internal func add(_ left: Any, _ right: Any) throws -> Any {
        if let l = left as? Int64, let r = right as? Int64 {
            let (result, overflow) = l.addingReportingOverflow(r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return result
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l + r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .add, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try checkedInteger(result) }
        return result
    }

    internal func subtract(_ left: Any, _ right: Any) throws -> Any {
        if let l = left as? Int64, let r = right as? Int64 {
            let (result, overflow) = l.subtractingReportingOverflow(r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return result
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l - r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .subtract, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try checkedInteger(result) }
        return result
    }

    internal func multiply(_ left: Any, _ right: Any) throws -> Any {
        if let l = left as? Int64, let r = right as? Int64 {
            let (result, overflow) = l.multipliedReportingOverflow(by: r)
            guard !overflow else { throw LiquidError.invalidValue("Integer overflow") }
            return result
        }
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        let binaryResult = l * r
        let result = (hasFloat ? decimalArithmetic(left, right, operation: .multiply, binaryResult: binaryResult) : nil) ?? binaryResult
        if !hasFloat, result == result.rounded(.towardZero) { return try checkedInteger(result) }
        return result
    }

    internal func divide(_ left: Any, _ right: Any) throws -> Any {
        // Integer division when both operands are integers (Shopify behavior: 5/3=1)
        if let l = left as? Int64, let r = right as? Int64 {
            guard r != 0 else { throw RenderError.divisionByZero() }
            guard !(l == Int64.min && r == -1) else { throw LiquidError.invalidValue("Integer overflow") }
            let quotient = l / r
            let remainder = l % r
            return remainder != 0 && ((l < 0) != (r < 0)) ? quotient - 1 : quotient
        }
        // Float division if either operand is actually a Double or float-like string
        let hasFloat = isFloatLike(left) || isFloatLike(right)
        let l = numericValue(left) ?? 0
        let r = numericValue(right) ?? 0
        guard r != 0 else {
            if hasFloat { return RuntimeNonFinite(value: l / r) }
            throw RenderError.divisionByZero()
        }
        let result = l / r
        // If neither input was a float, return Int (string coercion case)
        if !hasFloat, result == result.rounded(.towardZero) {
            return try checkedInteger(result)
        }
        return result
    }

    internal func modulo(_ left: Any, _ right: Any) throws -> Any {
        if let l = left as? Int64, let r = right as? Int64 {
            guard r != 0 else { throw RenderError.divisionByZero() }
            if l == Int64.min && r == -1 { return Int64(0) }
            let remainder = l % r
            return remainder != 0 && ((remainder < 0) != (r < 0)) ? remainder + r : remainder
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
            return try checkedInteger(result)
        }
        return result
    }

    // MARK: - Split Filter (shared implementation)

    internal func applySplitFilter(_ value: Any, separator: Any) -> Any {
        let str = stringify(value)
        if separator is NSNull {
            return str.isEmpty ? [Any]() : str.unicodeScalars.map { String($0) } as [Any]
        }
        let sep = stringify(separator)
        if sep.isEmpty {
            return str.isEmpty ? [Any]() : str.unicodeScalars.map { String($0) } as [Any]
        }
        // Ruby's split(" ") splits on ANY whitespace run
        if sep == " " {
            let parts = str.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            return parts.map { String($0) } as [Any]
        }
        // Ruby removes trailing empty fields while retaining leading and interior fields.
        var parts = str.components(separatedBy: sep)
        while parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }

    // Ruby arrays dispatch equality to each left-hand element. A boxed
    // string can compare equal to a plain string even though the reverse
    // comparison does not, so a symmetric hash key is insufficient here.
    private func containsBoxedString(_ array: [Any]) throws -> Bool {
        for value in array {
            try budget.step()
            if value is RuntimeHostString { return true }
            if let child = value as? [Any], try containsBoxedString(child) { return true }
        }
        return false
    }

    private func boxedArrayEqual(_ left: [Any], _ right: [Any]) throws -> Bool {
        guard left.count == right.count else { return false }
        for (lhs, rhs) in zip(left, right) {
            try budget.step()
            if let boxed = lhs as? RuntimeHostString {
                if let other = rhs as? RuntimeHostString {
                    if boxed.identity === other.identity { continue }
                    guard let leftText = boxed.value, let rightText = other.value,
                          leftText.utf8.elementsEqual(rightText.utf8) else { return false }
                    continue
                }
                guard let leftText = boxed.value else { return false }
                let rightText: String
                if rhs is [Any] || rhs is RuntimeObject || rhs is [String: Any] {
                    rightText = try rubyInspect(rhs)
                } else {
                    rightText = stringifyUnescapedPreservingSafeHTML(rhs)
                }
                if !leftText.utf8.elementsEqual(rightText.utf8) { return false }
            } else if rhs is RuntimeHostString {
                return false
            } else if let leftChild = lhs as? [Any] {
                guard let rightChild = rhs as? [Any], try boxedArrayEqual(leftChild, rightChild) else { return false }
            } else {
                if rhs is [Any] { return false }
                if try !isEqual(lhs, rhs) { return false }
            }
        }
        return true
    }

    internal func contains(_ haystack: Any, _ needle: Any) throws -> Bool {
        let haystack = systemPrimary(haystack); let needle = systemPrimary(needle)
        // Shopify: contains with false/nil/undefined needle always returns false
        if needle is Bool || needle is NSNull { return false }
        if let s = needle as? String, s.isEmpty { return false }  // undefined var

        if let str = haystack as? String {
            return str.range(of: stringify(needle), options: .literal) != nil
        }
        if hostSequenceContextEnabled, let sequence = haystack as? RuntimeHostSequence {
            return try sequence.values.contains { try isEqual($0, needle) }
        }
        if let array = haystack as? [Any] {
            return try array.contains { try isEqual($0, needle) }
        }
        return false
    }

    internal func getSize(_ value: Any) -> Int64 {
        let value = systemPrimary(value)
        return runtimeValueSize(value) ?? dictCount(value)?.liquidInteger ?? 0
    }


    internal func getFirst(_ value: Any) -> Any {
        let value = systemPrimary(value)
        if let string = value as? String { return string.unicodeScalars.first.map(String.init) ?? "" }
        if let array = value as? [Any], !array.isEmpty {
            return array[0]
        }
        if let pairs = orderedDictPairs(value), let first = pairs.first {
            return [first.key, first.value] as [Any]
        }
        return NSNull()
    }

    internal func getLast(_ value: Any) -> Any {
        let value = systemPrimary(value)
        if let string = value as? String { return string.unicodeScalars.last.map(String.init) ?? "" }
        if let array = value as? [Any], !array.isEmpty {
            return array[array.count - 1]
        }
        return ""
    }

    internal func isNilOrEmpty(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        if hostOpaqueContextEnabled, value is RuntimeHostOpaque { return false }
        switch value {
        case is NSNull:
            return true
        case let str as String:
            return str.isEmpty
        case let array as [Any]:
            return array.isEmpty
        case let dict as [String: Any]:
            return dict.isEmpty
        case let object as RuntimeObject:
            return object.isEmpty
        case let bool as Bool:
            return !bool
        default:
            // Check for empty string representation
            let str = stringify(value)
            return str.isEmpty || str == "\"\""
        }
    }

    internal func isEmpty(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        switch value {
        case let string as String: return string.isEmpty
        case let array as [Any]: return array.isEmpty
        case let object as RuntimeObject: return object.isEmpty
        case let object as [String: Any]: return object.isEmpty
        default: return false
        }
    }

    internal func isBlank(_ value: Any) -> Bool {
        let value = systemPrimary(value)
        if let boolean = value as? Bool { return !boolean }
        if value is NSNull { return true }
        if let string = value as? String { return string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return isEmpty(value)
    }

    internal func joinSeparator(_ value: Any) throws -> String {
        let value = systemPrimary(value)
        if value is RuntimeObject || value is [String: Any] || value is [Any] { return try rubyInspect(value) }
        return stringify(value)
    }

    internal func joinArray(_ value: Any, separator: String) throws -> String {
        guard let array = value as? [Any] else { return try renderStringify(value) }
        // Flatten nested arrays before joining (Shopify behavior).
        let flat = flattenArray(array)
        var parts: [String] = []
        parts.reserveCapacity(flat.count)
        for item in flat { parts.append(try renderStringify(item)) }
        return parts.joined(separator: separator)
    }

    internal func compareForSort(_ a: Any, _ b: Any) -> Bool {
        let a = systemPrimary(a); let b = systemPrimary(b)
        // Keep native integers exact instead of rounding through Double.
        if type(of: a) == Int64.self, type(of: b) == Int64.self,
           let left = a as? Int64, let right = b as? Int64 { return left < right }
        if type(of: a) == Int64.self, type(of: b) == Double.self,
           let left = a as? Int64, let right = b as? Double,
           let order = compareInteger(left, toFiniteDouble: right) { return order < 0 }
        if type(of: a) == Double.self, type(of: b) == Int64.self,
           let left = a as? Double, let right = b as? Int64,
           let order = compareInteger(right, toFiniteDouble: left) { return order > 0 }
        // Other admitted numeric representations keep their existing behavior.
        if let na = numericValue(a), let nb = numericValue(b),
           (a is Int64 || a is Double), (b is Int64 || b is Double) {
            return na < nb
        }
        return stringify(a) < stringify(b)
    }

    internal func compareForSortNatural(_ a: Any, _ b: Any) throws -> Bool {
        let a = systemPrimary(a); let b = systemPrimary(b)
        if a is NSNull { return false }
        if b is NSNull { return true }
        func sortString(_ value: Any) throws -> String {
            if value is RuntimeObject || value is [String: Any] || value is [Any] { return try rubyInspect(value) }
            return stringifyUnescaped(value)
        }
        return try sortString(a).lowercased() < sortString(b).lowercased()
    }

    internal func flattenArray(_ array: [Any]) -> [Any] {
        var result: [Any] = []
        for item in array {
            if let nested = systemPrimary(item) as? [Any] {
                result.append(contentsOf: flattenArray(nested))
            } else {
                result.append(item)
            }
        }
        return result
    }

    internal func reverseValue(_ value: Any) -> Any {
        let value = systemPrimary(value)
        if let array = value as? [Any] {
            return Array(array.reversed())
        }
        return value
    }

    internal func sortValue(_ value: Any) -> Any {
        let value = systemPrimary(value)
        if let array = value as? [Any] {
            return array.sorted { compareForSort($0, $1) }
        }
        return value
    }

    internal func roundNumber(_ value: Any, precision: Int) -> Any {
        if value is Bool { return Int64(0) }
        let num: Double
        switch value {
        case let d as Double: num = d
        case let i as Int64: if precision >= 0 { return i } else { num = Double(i) }
        case let n as NSNumber: num = n.doubleValue
        default:
            guard let n = numericValue(value) else { return Int64(0) }
            num = n
        }
        let result = roundedDouble(num, precision: precision)
        if precision <= 0, let integer = Int64(exactly: result) { return integer }
        return result
    }

    @inline(__always)
    internal func renderRoundedValueFast(_ value: Any, precision: Int) -> String {
        if value is Bool { return "0" }
        switch value {
        case let num as Double:
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        case let num as Int64:
            return precision >= 0
                ? String(num)
                : stringifyRoundedDouble(roundedDouble(Double(num), precision: precision))
        case let number as NSNumber:
            let doubleValue = number.doubleValue
            if precision >= 0, doubleValue.rounded(.towardZero) == doubleValue {
                return String(number.intValue)
            }
            return stringifyRoundedDouble(roundedDouble(doubleValue, precision: precision))
        case let string as String:
            guard let num = Double(string) else {
                return stringify(string)
            }
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        case let inline as InlineString:
            guard let num = Double(inline.string) else {
                return stringify(inline)
            }
            return stringifyRoundedDouble(roundedDouble(num, precision: precision))
        case let safeHTML as SafeHTML:
            guard let num = Double(safeHTML.value) else {
                return stringify(safeHTML)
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

    internal func getProperty(from object: Any, key: String) -> Any? {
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
