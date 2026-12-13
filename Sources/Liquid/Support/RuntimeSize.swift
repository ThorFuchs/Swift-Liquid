// SPDX-License-Identifier: Apache-2.0

// The typed public value domain. Nil means no size command; the filter's
// documented nil/unsupported fallback is zero. Text counts Unicode scalars.
// Sizes are Liquid integers (Int64). An integer's own size is its byte width,
// which is 8 on every platform because the integer domain is Int64.
internal func runtimeValueSize(_ value: Any) -> Int64? {
    if let range = value as? RuntimeRange { return range.count }
    if value is Int64 { return Int64(MemoryLayout<Int64>.size) }
    if let string = value as? String { return string.unicodeScalars.count.liquidInteger }
    if let array = value as? [Any] { return array.count.liquidInteger }
    if let object = value as? RuntimeObject { return object.count.liquidInteger }
    return nil
}

internal func runtimeSizeProperty(_ value: Any) -> Any? {
    if let object = value as? RuntimeObject { return object["size"] ?? object.count.liquidInteger }
    // Engine-created loop records expose their declared fields, including
    // length. They are not user-supplied maps with an implicit size command.
    if let fields = value as? [String: Any] { return fields["size"] }
    return runtimeValueSize(value)
}
