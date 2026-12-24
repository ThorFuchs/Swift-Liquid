// SPDX-License-Identifier: Apache-2.0

/// A path from a root name through fixed keys and indices, such as
/// `post.author.name` or `collections.posts[1].title`.
///
/// Field-read inspection reports paths as written; a bracket whose key is an
/// expression is a ``Step/dynamic`` step and is never resolved. Origin
/// recording reports resolved paths, where every step is a concrete key or
/// index. Names and keys compare by exact UTF-8 spelling, without Unicode
/// canonical-equivalence folding.
public struct LiquidFieldPath: Sendable, Hashable, CustomStringConvertible {
    /// One step after the root.
    public enum Step: Sendable, Hashable {
        /// A fixed key: `.name` or `["name"]`.
        case key(String)
        /// A fixed array index: `[1]`. Negative indices count from the end, as written.
        case index(Int64)
        /// A bracket whose key is an expression, such as `[key]`; not resolved.
        case dynamic

        /// Compares exact UTF-8 spellings, without Unicode canonical-equivalence folding.
        /// - Parameters:
        ///   - lhs: Left value.
        ///   - rhs: Right value.
        /// - Returns: Whether both values are spelled and structured the same.
        public static func == (lhs: Step, rhs: Step) -> Bool {
            switch (lhs, rhs) {
            case (.key(let left), .key(let right)): return left.utf8.elementsEqual(right.utf8)
            case (.index(let left), .index(let right)): return left == right
            case (.dynamic, .dynamic): return true
            default: return false
            }
        }

        /// Hashes the exact UTF-8 spelling, consistent with `==`.
        /// - Parameter hasher: The hasher to feed.
        public func hash(into hasher: inout Hasher) {
            switch self {
            case .key(let key):
                hasher.combine(0 as UInt8)
                for byte in key.utf8 { hasher.combine(byte) }
                hasher.combine(key.utf8.count)
            case .index(let index):
                hasher.combine(1 as UInt8); hasher.combine(index)
            case .dynamic:
                hasher.combine(2 as UInt8)
            }
        }
    }

    /// The root name, such as `post` or `collections`.
    public let root: String
    /// The steps after the root, in order.
    public let steps: [Step]

    /// Creates a path from a root and its steps.
    /// - Parameters:
    ///   - root: The root name, such as `collections`.
    ///   - steps: The steps after the root, in order.
    public init(_ root: String, steps: [Step] = []) {
        self.root = root
        self.steps = steps
    }

    /// Creates a path from a root and its steps:
    /// `LiquidFieldPath("collections", .key("posts"), .index(1))`.
    /// - Parameters:
    ///   - root: The root name, such as `collections`.
    ///   - steps: The steps after the root, in order.
    public init(_ root: String, _ steps: Step...) {
        self.init(root, steps: steps)
    }

    /// The path with one more step.
    /// - Parameter step: The step to append.
    /// - Returns: A new path; this one is unchanged.
    public func appending(_ step: Step) -> LiquidFieldPath {
        LiquidFieldPath(root, steps: steps + [step])
    }

    /// Whether any step is ``Step/dynamic``.
    public var isDynamic: Bool { steps.contains(.dynamic) }

    /// A Liquid-like spelling: `post.author.name`, `posts[1]`, `post[*]` for a
    /// dynamic step, and `post["a b"]` for a key that is not a plain identifier.
    public var description: String {
        var text = root
        for step in steps {
            switch step {
            case .key(let key):
                if LiquidFieldPath.isPlainIdentifier(key) { text += "." + key }
                else { text += "[\"" + key.replacingOccurrences(of: "\"", with: "\\\"") + "\"]" }
            case .index(let index): text += "[\(index)]"
            case .dynamic: text += "[*]"
            }
        }
        return text
    }

    /// Compares exact UTF-8 spellings, without Unicode canonical-equivalence folding.
    /// - Parameters:
    ///   - lhs: Left value.
    ///   - rhs: Right value.
    /// - Returns: Whether both values are spelled and structured the same.
    public static func == (lhs: LiquidFieldPath, rhs: LiquidFieldPath) -> Bool {
        lhs.root.utf8.elementsEqual(rhs.root.utf8) && lhs.steps == rhs.steps
    }

    /// Hashes the exact UTF-8 spelling, consistent with `==`.
    /// - Parameter hasher: The hasher to feed.
    public func hash(into hasher: inout Hasher) {
        for byte in root.utf8 { hasher.combine(byte) }
        hasher.combine(root.utf8.count)
        hasher.combine(steps)
    }

    private static func isPlainIdentifier(_ key: String) -> Bool {
        guard let first = key.utf8.first, first == 95 || (first | 0x20 >= 97 && first | 0x20 <= 122) else { return false }
        return key.utf8.allSatisfy { byte in
            byte == 95 || byte == 45 || byte == 63 || (byte >= 48 && byte <= 57) || (byte | 0x20 >= 97 && byte | 0x20 <= 122)
        }
    }
}

/// A byte range in the original source of one template.
public struct LiquidSourceRange: Sendable, Hashable {
    /// The template the range belongs to.
    public let template: LiquidSourceID
    /// UTF-8 byte offsets into that template's source.
    public let utf8: Range<Int>

    /// Creates a source range.
    /// - Parameters:
    ///   - template: The template the range belongs to.
    ///   - utf8: UTF-8 byte offsets into that template's source.
    public init(template: LiquidSourceID, utf8: Range<Int>) {
        self.template = template
        self.utf8 = utf8
    }
}

extension LiquidSourceID: Hashable {
    /// Compares exact UTF-8 spellings, without Unicode canonical-equivalence folding.
    /// - Parameters:
    ///   - lhs: Left value.
    ///   - rhs: Right value.
    /// - Returns: Whether both values are spelled and structured the same.
    public static func == (lhs: LiquidSourceID, rhs: LiquidSourceID) -> Bool {
        switch (lhs, rhs) {
        case (.root, .root): return true
        case (.partial(let left), .partial(let right)): return left.utf8.elementsEqual(right.utf8)
        default: return false
        }
    }

    /// Hashes the exact UTF-8 spelling, consistent with `==`.
    /// - Parameter hasher: The hasher to feed.
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .root: hasher.combine(0 as UInt8)
        case .partial(let name):
            hasher.combine(1 as UInt8)
            for byte in name.utf8 { hasher.combine(byte) }
            hasher.combine(name.utf8.count)
        }
    }
}
