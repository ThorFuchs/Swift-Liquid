// SPDX-License-Identifier: Apache-2.0
internal enum LiquidSpecialValue: String, Sendable, Hashable {
    case empty, blank
}

internal struct RuntimeRange: Sendable {
    let start: Int64
    let end: Int64
    // Checked at range admission (the distance is below the loop limit), so the
    // count never overflows; property access never materializes the range.
    var count: Int64 { start > end ? 0 : end - start + 1 }
    var description: String { "\(start)..\(end)" }
    var values: [RuntimeValue] { start > end ? [] : (start...end).map { .integer($0) } }

    func commandValue(for key: String) -> Int64? {
        switch key {
        case "first": return start
        case "last": return end
        case "size": return count
        default: return nil
        }
    }
}
