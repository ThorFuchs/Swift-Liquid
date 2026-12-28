// SPDX-License-Identifier: Apache-2.0

/// Evaluated filter arguments with typed accessors.
///
/// Accessors never coerce between Liquid types: `string(0)` accepts only a string,
/// `int(0)` only an integer. A missing argument or a value of another type throws
/// ``LiquidCallbackFailure``, which diagnostic rendering may recover like any other
/// filter failure. Use ``value(_:)`` or ``value(named:)`` to apply your own coercion.
/// Positions are zero-based; messages count arguments from 1, as written in a template.
public struct LiquidFilterArguments: Sendable, Equatable {
    /// Positional arguments in source order.
    public let positional: [LiquidValue]
    /// Named arguments in source order.
    public let named: LiquidObject

    /// Wraps the arguments a filter callback received.
    /// - Parameters:
    ///   - positional: Positional arguments in source order.
    ///   - named: Named arguments in source order.
    public init(_ positional: [LiquidValue] = [], named: LiquidObject = [:]) {
        self.positional = positional
        self.named = named
    }

    /// The number of positional arguments.
    public var count: Int { positional.count }

    /// A positional argument without a type check.
    /// - Parameter index: Zero-based position.
    /// - Returns: The value, or nil when the template passed fewer arguments.
    public func value(_ index: Int) -> LiquidValue? {
        // An explicit `.none`: `LiquidValue` is nil-literal convertible, so a bare
        // `nil` in a ternary would become `.some(.null)`.
        guard positional.indices.contains(index) else { return Optional<LiquidValue>.none }
        return positional[index]
    }

    /// A named argument without a type check.
    /// - Parameter name: Exact argument name.
    /// - Returns: The value, or nil when the template did not pass it.
    public func value(named name: String) -> LiquidValue? { named[name] }

    /// A required string argument.
    /// - Parameter index: Zero-based position.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is missing or not a string.
    public func string(_ index: Int) throws -> String {
        try required(index, "a string", \.stringValue)
    }

    /// An optional string argument.
    /// - Parameters:
    ///   - index: Zero-based position.
    ///   - defaultValue: Result when the template passed fewer arguments.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a string.
    public func string(_ index: Int, default defaultValue: String) throws -> String {
        try optional(index, defaultValue, "a string", \.stringValue)
    }

    /// A required integer argument.
    /// - Parameter index: Zero-based position.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is missing or not an integer.
    public func int(_ index: Int) throws -> Int64 {
        try required(index, "an integer", \.int64Value)
    }

    /// An optional integer argument.
    /// - Parameters:
    ///   - index: Zero-based position.
    ///   - defaultValue: Result when the template passed fewer arguments.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not an integer.
    public func int(_ index: Int, default defaultValue: Int64) throws -> Int64 {
        try optional(index, defaultValue, "an integer", \.int64Value)
    }

    /// A required number argument; integers that a `Double` represents exactly are accepted.
    /// - Parameter index: Zero-based position.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is missing or not a number.
    public func double(_ index: Int) throws -> Double {
        try required(index, "a number", \.doubleValue)
    }

    /// An optional number argument; integers that a `Double` represents exactly are accepted.
    /// - Parameters:
    ///   - index: Zero-based position.
    ///   - defaultValue: Result when the template passed fewer arguments.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a number.
    public func double(_ index: Int, default defaultValue: Double) throws -> Double {
        try optional(index, defaultValue, "a number", \.doubleValue)
    }

    /// A required Boolean argument.
    /// - Parameter index: Zero-based position.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is missing or not a Boolean.
    public func bool(_ index: Int) throws -> Bool {
        try required(index, "a boolean", \.boolValue)
    }

    /// An optional Boolean argument.
    /// - Parameters:
    ///   - index: Zero-based position.
    ///   - defaultValue: Result when the template passed fewer arguments.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a Boolean.
    public func bool(_ index: Int, default defaultValue: Bool) throws -> Bool {
        try optional(index, defaultValue, "a boolean", \.boolValue)
    }

    /// A named string argument.
    /// - Parameters:
    ///   - name: Exact argument name.
    ///   - defaultValue: Result when the template did not pass the argument.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a string.
    public func string(named name: String, default defaultValue: String) throws -> String {
        try optional(named: name, defaultValue, "a string", \.stringValue)
    }

    /// A named integer argument.
    /// - Parameters:
    ///   - name: Exact argument name.
    ///   - defaultValue: Result when the template did not pass the argument.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not an integer.
    public func int(named name: String, default defaultValue: Int64) throws -> Int64 {
        try optional(named: name, defaultValue, "an integer", \.int64Value)
    }

    /// A named number argument; integers that a `Double` represents exactly are accepted.
    /// - Parameters:
    ///   - name: Exact argument name.
    ///   - defaultValue: Result when the template did not pass the argument.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a number.
    public func double(named name: String, default defaultValue: Double) throws -> Double {
        try optional(named: name, defaultValue, "a number", \.doubleValue)
    }

    /// A named Boolean argument.
    /// - Parameters:
    ///   - name: Exact argument name.
    ///   - defaultValue: Result when the template did not pass the argument.
    /// - Throws: ``LiquidCallbackFailure`` when the argument is present but not a Boolean.
    public func bool(named name: String, default defaultValue: Bool) throws -> Bool {
        try optional(named: name, defaultValue, "a boolean", \.boolValue)
    }

    /// Rejects positional arguments beyond a maximum count.
    /// - Parameter maximum: The largest accepted number of positional arguments.
    /// - Throws: ``LiquidCallbackFailure`` when the template passed more.
    public func rejectExtraPositional(beyond maximum: Int) throws {
        guard positional.count <= maximum else {
            throw LiquidCallbackFailure("expected at most \(maximum) positional argument\(maximum == 1 ? "" : "s"), got \(positional.count)")
        }
    }

    /// Rejects named arguments outside an allowed set.
    /// - Parameter allowed: Accepted exact argument names.
    /// - Throws: ``LiquidCallbackFailure`` naming the first unknown argument in source order.
    public func rejectUnknownNamed(_ allowed: Set<String>) throws {
        if let unknown = named.entries.first(where: { !allowed.contains($0.key) }) {
            throw LiquidCallbackFailure("unknown named argument '\(unknown.key)'")
        }
    }

    private func required<T>(_ index: Int, _ kind: String, _ read: (LiquidValue) -> T?) throws -> T {
        guard let value = value(index) else {
            throw LiquidCallbackFailure("argument \(Self.ordinal(index)) is missing; expected \(kind)")
        }
        guard let typed = read(value) else {
            throw LiquidCallbackFailure("argument \(Self.ordinal(index)) must be \(kind), got \(value.kindName)")
        }
        return typed
    }

    private func optional<T>(_ index: Int, _ defaultValue: T, _ kind: String, _ read: (LiquidValue) -> T?) throws -> T {
        guard let value = value(index) else { return defaultValue }
        guard let typed = read(value) else {
            throw LiquidCallbackFailure("argument \(Self.ordinal(index)) must be \(kind), got \(value.kindName)")
        }
        return typed
    }

    private func optional<T>(named name: String, _ defaultValue: T, _ kind: String, _ read: (LiquidValue) -> T?) throws -> T {
        guard let value = named[name] else { return defaultValue }
        guard let typed = read(value) else {
            throw LiquidCallbackFailure("argument '\(name)' must be \(kind), got \(value.kindName)")
        }
        return typed
    }

    private static func ordinal(_ index: Int) -> String { index < 0 ? String(index) : String(index + 1) }
}

extension LiquidValue {
    /// The text of a `.string` value; nil for every other case.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The integer of an `.integer` value; nil for every other case, including numbers.
    public var int64Value: Int64? {
        if case .integer(let value) = self { return value }
        return nil
    }

    /// The number of a `.number` value, or of an `.integer` value that a `Double`
    /// represents exactly; nil otherwise.
    public var doubleValue: Double? {
        switch self {
        case .number(let value): return value
        case .integer(let value): return Double(exactly: value)
        default: return nil
        }
    }

    /// The Boolean of a `.bool` value; nil for every other case. This is not Liquid truthiness.
    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// The elements of an `.array` value; nil for every other case.
    public var arrayValue: [LiquidValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    /// The object of an `.object` value; nil for every other case.
    public var objectValue: LiquidObject? {
        if case .object(let value) = self { return value }
        return nil
    }

    /// Whether the value is Liquid's `nil`.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    internal var kindName: String {
        switch self {
        case .null: "nil"
        case .bool: "a boolean"
        case .integer: "an integer"
        case .number: "a number"
        case .string: "a string"
        case .array: "an array"
        case .object: "an object"
        }
    }
}
