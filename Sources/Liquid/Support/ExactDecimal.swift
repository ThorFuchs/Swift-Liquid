// SPDX-License-Identifier: Apache-2.0

/// A small exact decimal `significand × 10^exponent` for Liquid's float
/// arithmetic (`plus`, `minus`, `times`).
///
/// Shopify Liquid converts a Float operand to `BigDecimal(float.to_s)`, does
/// the arithmetic exactly and converts the result back with `to_f`. The
/// Foundation `Decimal` route does the same but goes through
/// `Decimal(string:locale:)` and `NSDecimalNumber.stringValue` for every
/// operand and result, which dominated `times` in profiles. This type covers
/// the common case (operands with up to 18 significant digits and moderate
/// exponents, results that fit in Int64) without strings or Foundation; any
/// value outside that range returns `nil` and the caller keeps the
/// Foundation route, so results are identical.
internal struct ExactDecimal: Equatable {
    let significand: Int64
    let exponent: Int

    /// Operand exponents stay far inside Foundation Decimal's range (-128...127),
    /// where the Foundation route is exact too.
    private static let exponentLimit = 30

    init?(significand: Int64, exponent: Int) {
        guard abs(exponent) <= Self.exponentLimit else { return nil }
        self.significand = significand
        self.exponent = exponent
    }

    /// The operand the Foundation route builds: integers exactly, everything
    /// else from the shortest round-trip spelling of its Double value.
    init?(liquidOperand value: RuntimeValue, numericValue: (RuntimeValue) -> Double?) {
        if case .integer(let integer) = value {
            self.init(significand: integer, exponent: 0)
            return
        }
        let number = numericValue(value) ?? 0
        guard number.isFinite else { return nil }
        self.init(shortestSpelling: number.description)
    }

    /// Parses Swift's `Double.description` forms: `12.5`, `-0.0`, `1e-05`,
    /// `1.2345e+20`.
    init?(shortestSpelling text: String) {
        var significand: Int64 = 0
        var exponent = 0
        var negative = false
        var digits = 0
        var afterPoint = false
        var iterator = text.utf8.makeIterator()
        var byte = iterator.next()
        if byte == UInt8(ascii: "-") { negative = true; byte = iterator.next() }
        while let current = byte {
            if current == UInt8(ascii: ".") {
                guard !afterPoint else { return nil }
                afterPoint = true
            } else if current >= UInt8(ascii: "0") && current <= UInt8(ascii: "9") {
                // Leading zeros carry no significant digit.
                if significand != 0 || current != UInt8(ascii: "0") { digits += 1 }
                guard digits <= 18 else { return nil }
                significand = significand * 10 + Int64(current - UInt8(ascii: "0"))
                if afterPoint { exponent -= 1 }
            } else if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
                guard let power = Self.parseExponent(&iterator) else { return nil }
                exponent += power
                break
            } else {
                return nil
            }
            byte = iterator.next()
        }
        self.init(significand: negative ? -significand : significand, exponent: exponent)
    }

    private static func parseExponent(_ iterator: inout String.UTF8View.Iterator) -> Int? {
        var negative = false
        var value = 0
        var sawDigit = false
        while let byte = iterator.next() {
            switch byte {
            case UInt8(ascii: "+") where !sawDigit: continue
            case UInt8(ascii: "-") where !sawDigit: negative = true
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                sawDigit = true
                value = value * 10 + Int(byte - UInt8(ascii: "0"))
                guard value < 1_000 else { return nil }
            default: return nil
            }
        }
        return sawDigit ? (negative ? -value : value) : nil
    }

    func multiplied(by other: Self) -> Self? {
        let (product, overflow) = significand.multipliedReportingOverflow(by: other.significand)
        guard !overflow else { return nil }
        return Self(significand: product, exponent: exponent + other.exponent)
    }

    func added(to other: Self, negatingOther: Bool) -> Self? {
        var right = other.significand
        if negatingOther {
            guard right != .min else { return nil }
            right = -right
        }
        var left = significand
        let common = min(exponent, other.exponent)
        guard let scaledLeft = Self.scale(left, by: exponent - common),
              let scaledRight = Self.scale(right, by: other.exponent - common) else { return nil }
        left = scaledLeft
        let (sum, overflow) = left.addingReportingOverflow(scaledRight)
        guard !overflow else { return nil }
        return Self(significand: sum, exponent: common)
    }

    private static func scale(_ value: Int64, by power: Int) -> Int64? {
        guard power > 0 else { return value }
        guard power < powersOfTen.count else { return nil }
        let (scaled, overflow) = value.multipliedReportingOverflow(by: Int64(powersOfTen[power]))
        return overflow ? nil : scaled
    }

    /// The Double nearest to the exact value (round half to even), or `nil`
    /// when it would not be finite.
    var nearestDouble: Double? {
        let magnitude = significand.magnitude
        // Both factors are exact Doubles, so one IEEE operation rounds the
        // exact value correctly (Clinger's fast path).
        if magnitude <= 1 << 53 && abs(exponent) <= 22 {
            let base = Double(significand)
            return exponent >= 0 ? base * Self.exactPowersOfTen[exponent] : base / Self.exactPowersOfTen[-exponent]
        }
        // Swift's decimal parser rounds correctly as well.
        guard let number = Double("\(significand)e\(exponent)"), number.isFinite else { return nil }
        return number
    }

    private static let powersOfTen: [UInt64] = (0...18).map { power in (0..<power).reduce(1) { value, _ in value * 10 } }
    private static let exactPowersOfTen: [Double] = (0...22).map { power in (0..<power).reduce(1.0) { value, _ in value * 10 } }
}
