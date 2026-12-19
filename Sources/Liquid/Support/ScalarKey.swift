// SPDX-License-Identifier: Apache-2.0

// Liquid string keys preserve scalar spelling; Swift's canonically equivalent
// String equality must not merge distinct Liquid properties.
internal struct ScalarKey: Hashable, Sendable {
    let string: String
    init(_ string: String) { self.string = string }
    static func == (lhs: Self, rhs: Self) -> Bool { utf8BytesEqual(lhs.string, rhs.string) }
    func hash(into hasher: inout Hasher) { hashUTF8Bytes(string, into: &hasher) }
}

/// Byte-wise UTF-8 equality (not canonical equivalence), with a length check
/// and a contiguous-buffer comparison before the generic element walk.
@inline(__always)
internal func utf8BytesEqual(_ lhs: String, _ rhs: String) -> Bool {
    let left = lhs.utf8, right = rhs.utf8
    guard left.count == right.count else { return false }
    if let equal = left.withContiguousStorageIfAvailable({ leftBytes in
        right.withContiguousStorageIfAvailable { leftBytes.elementsEqual($0) }
    }), let equal {
        return equal
    }
    return left.elementsEqual(right)
}

/// Hashes exactly the UTF-8 bytes that `utf8BytesEqual` compares, in one
/// bulk combine instead of one combine per byte.
@inline(__always)
internal func hashUTF8Bytes(_ string: String, into hasher: inout Hasher) {
    if string.utf8.withContiguousStorageIfAvailable({ hasher.combine(bytes: UnsafeRawBufferPointer($0)) }) == nil {
        Array(string.utf8).withUnsafeBytes { hasher.combine(bytes: $0) }
    }
}

internal struct RuntimeVariables: ExpressibleByDictionaryLiteral, Sequence {
    private var storage: [ScalarKey: RuntimeValue] = [:]
    init(_ pairs: [(String, RuntimeValue)] = []) { for (key, value) in pairs { storage[ScalarKey(key)] = value } }
    init(dictionaryLiteral elements: (String, RuntimeValue)...) { self.init(elements) }
    subscript(_ key: String) -> RuntimeValue? {
        get { storage[ScalarKey(key)] }
        set {
            if newValue?.isSpecial == true { storage[ScalarKey(key)] = "" }
            else { storage[ScalarKey(key)] = newValue }
        }
    }
    mutating func reserveCapacity(_ count: Int) { storage.reserveCapacity(count) }
    var isEmpty: Bool { storage.isEmpty }
    var count: Int { storage.count }
    mutating func removeValue(forKey key: String) { storage.removeValue(forKey: ScalarKey(key)) }
    mutating func removeAll(keepingCapacity: Bool) { storage.removeAll(keepingCapacity: keepingCapacity) }
    func makeIterator() -> IndexingIterator<[(key: String, value: RuntimeValue)]> {
        storage.map { (key: $0.key.string, value: $0.value) }.makeIterator()
    }
}
