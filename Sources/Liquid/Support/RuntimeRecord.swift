// SPDX-License-Identifier: Apache-2.0

/// Storage of an engine record (`forloop`, `tablerowloop`, `block`, literal
/// hashes). Keys follow `[String: RuntimeValue]` semantics (String equality);
/// iteration order is unspecified, as it was for the dictionary, so every
/// consumer that shows a record sorts its keys.
///
/// Records are small: entries live in an array searched linearly, and fields
/// at a known position can be rewritten without a key lookup, which the
/// per-iteration loop records use. Larger records keep a key index.
internal struct RuntimeRecord: Sequence, ExpressibleByDictionaryLiteral {
    typealias Element = (key: String, value: RuntimeValue)

    private static let linearLimit = 16
    private var entries: [Element] = []
    private var index: [String: Int]?

    init() {}

    init(dictionaryLiteral elements: (String, RuntimeValue)...) {
        entries.reserveCapacity(elements.count)
        for (key, value) in elements { self[key] = value }
    }

    private func position(of key: String) -> Int? {
        if let index { return index[key] }
        for position in entries.indices where entries[position].key == key { return position }
        return nil
    }

    subscript(_ key: String) -> RuntimeValue? {
        get { position(of: key).map { entries[$0].value } }
        set {
            if let position = position(of: key) {
                if let newValue {
                    entries[position].value = newValue
                } else {
                    entries.remove(at: position)
                    rebuildIndex()
                }
                return
            }
            guard let newValue else { return }
            entries.append((key, newValue))
            if index != nil { index![key] = entries.count - 1 } else if entries.count > Self.linearLimit { rebuildIndex() }
        }
    }

    private mutating func rebuildIndex() {
        guard entries.count > Self.linearLimit else { index = nil; return }
        var built: [String: Int] = [:]
        built.reserveCapacity(entries.count)
        for (position, entry) in entries.enumerated() { built[entry.key] = position }
        index = built
    }

    /// The position a key was stored at; valid until a key is removed.
    func position(forKey key: String) -> Int? { position(of: key) }

    /// Rewrites the value at a position from `position(forKey:)`.
    mutating func setValue(_ value: RuntimeValue, at position: Int) { entries[position].value = value }

    mutating func reserveCapacity(_ count: Int) { entries.reserveCapacity(count) }

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }
    var keys: [String] { entries.map(\.key) }

    func makeIterator() -> IndexingIterator<[Element]> { entries.makeIterator() }

    func mapValues<T>(_ transform: (RuntimeValue) throws -> T) rethrows -> [String: T] {
        var result: [String: T] = [:]
        result.reserveCapacity(entries.count)
        for entry in entries { result[entry.key] = try transform(entry.value) }
        return result
    }
}
