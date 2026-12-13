// SPDX-License-Identifier: Apache-2.0

// Liquid integers are `Int64` on every platform (ADR 0003). Native `Int` stays the
// type of sizes, counts and indices; values crossing into the Liquid domain are
// widened with `liquidInteger`, and values crossing back are narrowed with
// `nativeIndex`, which never truncates.

extension Int {
    /// The Liquid value-domain representation of a native size, count or index.
    @inline(__always) var liquidInteger: Int64 { Int64(self) }
}

extension Int64 {
    /// The native index for this Liquid integer, or nil when it does not fit the
    /// platform's `Int` (only possible on 32-bit targets).
    @inline(__always) var nativeIndex: Int? { Int(exactly: self) }

    /// The native count for this Liquid integer, clamped to the platform's `Int`.
    /// Use only where a larger value has the same meaning as `Int.max`, such as
    /// "take at most this many" or "skip at least this many".
    @inline(__always) var clampedCount: Int {
        if self > Int64(Int.max) { return Int.max }
        if self < Int64(Int.min) { return Int.min }
        return Int(self)
    }
}

#if DEBUG
import Foundation
private let tripwireLock = NSLock()
nonisolated(unsafe) private var tripwireSites: Set<String> = []
/// Migration aid: LIQUID_INT_TRIPWIRE=log reports each site once instead of trapping.
func integerDomainViolation(_ site: String) {
    if ProcessInfo.processInfo.environment["LIQUID_INT_TRIPWIRE"] == "log" {
        tripwireLock.lock(); defer { tripwireLock.unlock() }
        if tripwireSites.insert(site).inserted { FileHandle.standardError.write(Data("INT-TRIPWIRE \(site)\n".utf8)) }
        return
    }
    assertionFailure("native Int in the Liquid value domain at \(site)")
}
/// Debug tripwire: a runtime value must never carry a native `Int`, because its
/// width differs between platforms. Checks the value and, one level deep, array
/// elements and object values.
func assertLiquidIntegerDomain(_ value: Any, _ site: @autoclosure () -> String = "", function: StaticString = #function) {
    func check(_ element: Any) {
        if type(of: element) == Int.self { integerDomainViolation("\(function) \(site())") }
    }
    check(value)
    if let array = value as? [Any] { array.forEach(check) }
    if let object = value as? RuntimeObject { object.elements.forEach { check($0.value) } }
    if let dictionary = value as? [String: Any] { dictionary.values.forEach(check) }
}
#else
@inline(__always) func assertLiquidIntegerDomain(_ value: Any, _ site: @autoclosure () -> String = "", function: StaticString = #function) {}
#endif
