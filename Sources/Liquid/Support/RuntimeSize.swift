// SPDX-License-Identifier: Apache-2.0

// The typed public value domain. Nil means no size command; the filter's
// documented nil/unsupported fallback is zero. Text counts Unicode scalars.
// Sizes are Liquid integers (Int64). An integer's own size is its byte width,
// which is 8 on every platform because the integer domain is Int64.
internal func runtimeValueSize(_ value: RuntimeValue) -> Int64? {
    switch value {
    case .range(let range): return range.count
    case .integer: return Int64(MemoryLayout<Int64>.size)
    case .string(let string): return string.unicodeScalars.count.liquidInteger
    case .array(let array): return array.count.liquidInteger
    case .object(let object): return object.count.liquidInteger
    default: return nil
    }
}

internal func runtimeSizeProperty(_ value: RuntimeValue) -> RuntimeValue? {
    switch value {
    case .object(let object): return object["size"] ?? .integer(object.count.liquidInteger)
    // Engine-created loop records expose their declared fields, including
    // length. They are not user-supplied maps with an implicit size command.
    case .record(let fields): return fields["size"]
    default: return runtimeValueSize(value).map { .integer($0) }
    }
}
