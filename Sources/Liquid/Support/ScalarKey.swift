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
    // Render scopes usually hold a handful of names. Up to `smallLimit` entries
    // live in an array searched by byte comparison, which avoids hashing every
    // lookup; larger scopes move to a dictionary. Iteration order is not part
    // of the contract either way.
    private static let smallLimit = 8
    private var small: [(key: ScalarKey, value: RuntimeValue)] = []
    private var large: [ScalarKey: RuntimeValue]?

    init(_ pairs: [(String, RuntimeValue)] = []) {
        if pairs.count > Self.smallLimit {
            var storage: [ScalarKey: RuntimeValue] = [:]
            storage.reserveCapacity(pairs.count)
            for (key, value) in pairs { storage[ScalarKey(key)] = value }
            large = storage
        } else {
            small.reserveCapacity(pairs.count)
            for (key, value) in pairs { store(ScalarKey(key), value) }
        }
    }
    init(dictionaryLiteral elements: (String, RuntimeValue)...) { self.init(elements) }

    private func smallIndex(_ key: ScalarKey) -> Int? {
        for index in small.indices where small[index].key == key { return index }
        return nil
    }

    private mutating func store(_ key: ScalarKey, _ value: RuntimeValue?) {
        if large != nil {
            large![key] = value
            return
        }
        if let index = smallIndex(key) {
            if let value { small[index].value = value } else { small.remove(at: index) }
            return
        }
        guard let value else { return }
        if small.count < Self.smallLimit {
            small.append((key, value))
            return
        }
        var storage: [ScalarKey: RuntimeValue] = [:]
        storage.reserveCapacity(small.count * 2)
        for entry in small { storage[entry.key] = entry.value }
        storage[key] = value
        small.removeAll()
        large = storage
    }

    subscript(_ key: String) -> RuntimeValue? {
        get {
            let key = ScalarKey(key)
            if let large { return large[key] }
            return smallIndex(key).map { small[$0].value }
        }
        set {
            if newValue?.isSpecial == true { store(ScalarKey(key), "") }
            else { store(ScalarKey(key), newValue) }
        }
    }
    mutating func reserveCapacity(_ count: Int) {
        if let _ = large { large!.reserveCapacity(count) }
        else if count <= Self.smallLimit { small.reserveCapacity(count) }
    }
    var isEmpty: Bool { large?.isEmpty ?? small.isEmpty }
    var count: Int { large?.count ?? small.count }
    mutating func removeValue(forKey key: String) { store(ScalarKey(key), nil) }
    mutating func removeAll(keepingCapacity: Bool) {
        if large != nil { large!.removeAll(keepingCapacity: keepingCapacity) }
        else { small.removeAll(keepingCapacity: keepingCapacity) }
    }
    func makeIterator() -> IndexingIterator<[(key: String, value: RuntimeValue)]> {
        if let large { return large.map { (key: $0.key.string, value: $0.value) }.makeIterator() }
        return small.map { (key: $0.key.string, value: $0.value) }.makeIterator()
    }
}
