// SPDX-License-Identifier: Apache-2.0
import Foundation

// Structural identity for standard values, used by uniq without serialization
// or canonically equivalent String hashing.
internal indirect enum RuntimeEqualityKey: Hashable {
    case null, boolean(Bool), integer(Int64), number(Double), string(ScalarKey)
    case array([RuntimeEqualityKey]), object([Member]), range(Int64, Int64), opaque(ObjectIdentifier)
    struct Member: Hashable { let key: ScalarKey; let value: RuntimeEqualityKey }

    static func make(_ value: RuntimeValue) -> Self? {
        switch value {
        case .system(let wrapped): return make(wrapped.primary)
        case .null: return .null
        case .bool(let value): return .boolean(value)
        case .integer(let value): return .integer(value)
        case .number(let value):
            if let integer = Int64(exactly: value) { return .integer(integer) }
            return .number(value)
        case .string(let value): return .string(ScalarKey(value))
        case .safeHTML(let value): return .string(ScalarKey(value.value))
        case .range(let range): return .range(range.start, range.end)
        case .array(let values):
            var keys: [Self] = []
            keys.reserveCapacity(values.count)
            for value in values { guard let key = make(value) else { return nil }; keys.append(key) }
            return .array(keys)
        case .object(let object): return members(Array(object))
        case .record(let object): return members(object.map { (key: $0.key, value: $0.value) })
        case .hostString(let wrapped): return wrapped.value.map { .string(ScalarKey($0)) } ?? .null
        case .hostOpaque(let opaque): return .opaque(ObjectIdentifier(opaque.identity))
        default: return nil
        }
    }

    private static func members(_ values: [(key: String, value: RuntimeValue)]) -> Self? {
        var members: [Member] = []
        for (key, value) in values {
            guard let value = make(value) else { return nil }
            members.append(Member(key: ScalarKey(key), value: value))
        }
        members.sort { $0.key.string.utf8.lexicographicallyPrecedes($1.key.string.utf8) }
        return .object(members)
    }
}
