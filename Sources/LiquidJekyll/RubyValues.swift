// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import Liquid

/// Ruby's `to_s`, `inspect` and `<=>` for Liquid values, as Jekyll's filters see them
/// (Ruby 3.3: `Hash#inspect` writes `"key"=>value`).
enum RubyValues {
    static func toS(_ value: LiquidValue) -> String {
        switch value {
        case .null: ""
        case .bool(let flag): flag ? "true" : "false"
        case .integer(let integer): String(integer)
        case .number(let number): float(number)
        case .string(let string): string
        case .array, .object: inspect(value)
        }
    }

    static func inspect(_ value: LiquidValue) -> String {
        switch value {
        case .null: "nil"
        case .bool, .integer, .number: toS(value)
        case .string(let string): inspect(string)
        case .array(let values): "[" + values.map(inspect).joined(separator: ", ") + "]"
        case .object(let object):
            "{" + object.entries.map { inspect($0.key) + "=>" + inspect($0.value) }.joined(separator: ", ") + "}"
        }
    }

    /// `String#inspect` for a UTF-8 string.
    static func inspect(_ string: String) -> String {
        var result = "\""
        let scalars = Array(string.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            case "\u{0C}": result += "\\f"
            case "\u{0B}": result += "\\v"
            case "\u{08}": result += "\\b"
            case "\u{07}": result += "\\a"
            case "\u{1B}": result += "\\e"
            case "#":
                let next = index + 1 < scalars.count ? scalars[index + 1] : " "
                result += next == "{" || next == "$" || next == "@" ? "\\#" : "#"
            case _ where scalar.value < 0x20: result += "\\u" + hex(scalar.value, width: 4)
            case "\u{7F}": result += "\\x7F"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .unassigned, .surrogate, .privateUse, .lineSeparator, .paragraphSeparator:
                    result += scalar.value > 0xFFFF ? "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
                        : "\\u" + hex(scalar.value, width: 4)
                default: result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }

    /// `Float#to_s`: shortest round trip, exponent form below 1e-4 and from 1e16.
    static func float(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
        if number == 0 { return number.sign == .minus ? "-0.0" : "0.0" }
        let magnitude = abs(number)
        var text = "\(number)"
        if magnitude >= 1e16 || magnitude < 1e-4 {
            // Swift writes 1e+16 or 1.5e-05; Ruby writes 1.0e+16 and 1.5e-05.
            if !text.contains("e") {
                text = exponentForm(number)
            }
            let parts = text.split(separator: "e", maxSplits: 1).map(String.init)
            var mantissa = parts[0]
            var exponent = parts[1]
            if !mantissa.contains(".") { mantissa += ".0" }
            if !exponent.hasPrefix("-") && !exponent.hasPrefix("+") { exponent = "+" + exponent }
            let sign = exponent.removeFirst()
            if exponent.count < 2 { exponent = "0" + exponent }
            return mantissa + "e" + String(sign) + exponent
        }
        if text.contains("e") { text = plainForm(number) }
        if !text.contains(".") { text += ".0" }
        return text
    }

    private static func exponentForm(_ number: Double) -> String {
        var exponent = 0
        var mantissa = abs(number)
        while mantissa >= 10 { mantissa /= 10; exponent += 1 }
        while mantissa < 1 { mantissa *= 10; exponent -= 1 }
        return (number < 0 ? "-" : "") + "\(mantissa)e\(exponent)"
    }

    private static func plainForm(_ number: Double) -> String {
        // Below 1e16 every double prints exactly without an exponent when its digits
        // are moved; Swift only uses exponents here for values like 1e-4 (excluded above).
        let text = "\(number)"
        guard let e = text.firstIndex(of: "e"), let exponent = Int(text[text.index(after: e)...]) else { return text }
        var digits = text[..<e].replacingOccurrences(of: "-", with: "")
        let negative = number < 0
        var point = digits.firstIndex(of: ".").map { digits.distance(from: digits.startIndex, to: $0) } ?? digits.count
        digits = digits.replacingOccurrences(of: ".", with: "")
        point += exponent
        if point <= 0 {
            digits = String(repeating: "0", count: -point + 1) + digits
            point = 1
        } else if point > digits.count {
            digits += String(repeating: "0", count: point - digits.count)
        }
        let index = digits.index(digits.startIndex, offsetBy: point)
        var fraction = String(digits[index...])
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return (negative ? "-" : "") + digits[..<index] + "." + (fraction.isEmpty ? "0" : fraction)
    }

    private static func hex(_ value: UInt32, width: Int) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    /// `a <=> b` for the value kinds Liquid has; nil when Ruby's comparison returns nil.
    static func compare(_ a: LiquidValue, _ b: LiquidValue) -> Int? {
        switch (a, b) {
        case (.integer(let x), .integer(let y)): return x < y ? -1 : x == y ? 0 : 1
        case (.integer(let x), .number(let y)): return compare(Double(x), y)
        case (.number(let x), .integer(let y)): return compare(x, Double(y))
        case (.number(let x), .number(let y)): return compare(x, y)
        case (.string(let x), .string(let y)): return compare(x, y)
        case (.bool(let x), .bool(let y)): return x == y ? 0 : nil
        case (.null, .null): return 0
        case (.array(let x), .array(let y)):
            for (left, right) in zip(x, y) {
                guard let order = compare(left, right) else { return nil }
                if order != 0 { return order }
            }
            return x.count < y.count ? -1 : x.count == y.count ? 0 : 1
        case (.object(let x), .object(let y)): return x == y ? 0 : nil
        default: return nil
        }
    }

    static func compare(_ x: String, _ y: String) -> Int {
        if x == y { return 0 }
        return x.utf8.lexicographicallyPrecedes(y.utf8) ? -1 : 1
    }

    private static func compare(_ x: Double, _ y: Double) -> Int? {
        if x.isNaN || y.isNaN { return nil }
        return x < y ? -1 : x == y ? 0 : 1
    }

    /// The Ruby class name in messages such as "comparison of String with 2 failed".
    static func className(_ value: LiquidValue) -> String {
        switch value {
        case .null: "NilClass"
        case .bool(let flag): flag ? "TrueClass" : "FalseClass"
        case .integer: "Integer"
        case .number: "Float"
        case .string: "String"
        case .array: "Array"
        case .object: "Hash"
        }
    }
}
#endif
