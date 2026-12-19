// SPDX-License-Identifier: Apache-2.0

// Invocation-local bridge used by the adapted evaluator. No values cross a task boundary.
/// Objects up to this size are searched linearly: comparing a few keys
/// byte-wise costs less than building and probing a hash index per render.
private let runtimeObjectLinearLimit = 8

internal struct RuntimeObject: RandomAccessCollection {
    typealias Element = (key: String, value: RuntimeValue)
    let elements: [Element]
    private let positions: [ScalarKey: Int]
    init(uniqueKeysWithValues pairs: [(String, RuntimeValue)]) {
        elements = pairs.map { (key: $0.0, value: $0.1) }
        if pairs.count > runtimeObjectLinearLimit {
            var index: [ScalarKey: Int] = [:]
            index.reserveCapacity(pairs.count)
            for (offset, pair) in pairs.enumerated() { index[ScalarKey(pair.0)] = offset }
            positions = index
        } else {
            positions = [:]
        }
    }
    init(_ object: LiquidObject) {
        elements = object.entries.map { (key: $0.key, value: $0.value.runtimeValue) }
        if elements.count > runtimeObjectLinearLimit {
            var index: [ScalarKey: Int] = [:]
            index.reserveCapacity(elements.count)
            for (offset, element) in elements.enumerated() { index[ScalarKey(element.key)] = offset }
            positions = index
        } else {
            positions = [:]
        }
    }
    var startIndex: Int { elements.startIndex }
    var endIndex: Int { elements.endIndex }
    subscript(position: Int) -> Element { elements[position] }
    subscript(key: String) -> RuntimeValue? {
        if !positions.isEmpty { return positions[ScalarKey(key)].map { elements[$0].value } }
        for element in elements where utf8BytesEqual(element.key, key) { return element.value }
        return nil
    }
}
