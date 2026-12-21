// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON

/// How JSON numbers become Liquid integers and floating-point values.
///
/// A number spelled without a fraction or exponent is an integer and must fit
/// `Int64` exactly. A number spelled with a fraction or exponent becomes the
/// nearest finite `Double`. Anything else is rejected with a JSON Pointer, unless a
/// named lossy policy admits it. See ADR 0001 (decision D9) and ADR 0003.
public struct LiquidJSONNumberPolicy: Sendable, Equatable, CustomStringConvertible {
    enum Rule: Sendable, Equatable { case standard, nearestDouble, shortestRoundTrip }
    let rule: Rule

    /// The default rule: integers must fit `Int64`; fractions and exponents
    /// round to the nearest finite `Double`; anything outside both throws.
    public static let standard = Self(rule: .standard)
    /// A lossy rule: integers outside `Int64` become the nearest finite `Double`
    /// instead of throwing, as the 3.0 reader did. Numbers beyond the finite
    /// `Double` range still throw.
    public static let nearestDouble = Self(rule: .nearestDouble)

    /// A strict rule for content pipelines: like ``standard``, but a fraction or
    /// exponent converts only when Swift's shortest `Double` spelling denotes the same
    /// decimal. `0.1` converts; `0.10000000000000000001` throws with its pointer.
    public static let shortestRoundTrip = Self(rule: .shortestRoundTrip)

    /// The policy name.
    public var description: String {
        switch rule {
        case .standard: "standard"
        case .nearestDouble: "nearestDouble"
        case .shortestRoundTrip: "shortestRoundTrip"
        }
    }
}

extension LiquidValue {
    /// Parses a complete UTF-8 JSON document with Swift-JSON and converts it.
    ///
    /// Object member order is preserved. Malformed syntax, duplicate keys, trailing
    /// data and limit violations throw ``LiquidJSONError`` with a byte offset,
    /// line and column; rejected numbers also name their JSON Pointer.
    /// - Parameters:
    ///   - bytes: UTF-8 JSON text.
    ///   - limits: Swift-JSON limits for parsing and number conversion.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError``, or `CancellationError`.
    public init<Bytes: Collection<UInt8>>(parsing bytes: Bytes, limits: JSONLimits = .balanced,
                                          numbers: LiquidJSONNumberPolicy = .standard) throws {
        let input = Array(bytes)
        let json: JSON
        do { json = try JSON.parse(input, options: .init(limits: limits)) }
        catch let failure as JSONFailure where failure.category.rawValue == "cancellation" { throw CancellationError() }
        catch let failure as JSONFailure { throw LiquidJSONError(failure, pointer: nil).located(in: input) }
        self = try LiquidJSONConversion.value(json, limits: limits, numbers: numbers)
    }

    /// Parses a complete JSON document with Swift-JSON and converts it.
    ///
    /// - Parameters:
    ///   - text: JSON text.
    ///   - limits: Swift-JSON limits for parsing and number conversion.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError``, or `CancellationError`.
    public init(parsing text: String, limits: JSONLimits = .balanced,
                numbers: LiquidJSONNumberPolicy = .standard) throws {
        try self.init(parsing: text.utf8, limits: limits, numbers: numbers)
    }

    /// Converts a Swift-JSON value, preserving object member order.
    ///
    /// - Parameters:
    ///   - json: The JSON value.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError`` naming the JSON Pointer of a rejected number,
    ///   or `CancellationError`.
    public init(_ json: JSON, numbers: LiquidJSONNumberPolicy = .standard) throws {
        self = try LiquidJSONConversion.value(json, limits: .balanced, numbers: numbers)
    }
}

extension LiquidValue {
    /// Encodes a model with Swift-JSON's `JSONValueEncoder` and converts the result.
    ///
    /// The encoder uses no reflection. Swift integers become Liquid integers and
    /// `Double` values stay floating-point, under the chosen number policy.
    /// - Parameters:
    ///   - value: The model to encode.
    ///   - options: Swift-JSON coding options, including limits and date strategy.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError``, the model's `EncodingError`, or `CancellationError`.
    public init(encoding value: some Encodable, options: JSONCodingOptions = .init(),
                numbers: LiquidJSONNumberPolicy = .standard) throws {
        let json: JSON
        do { json = try JSONValueEncoder(options: options).encode(value) }
        catch let failure as JSONFailure where failure.category.rawValue == "cancellation" { throw CancellationError() }
        catch let failure as JSONFailure { throw LiquidJSONError(failure, pointer: nil) }
        self = try LiquidJSONConversion.value(json, limits: options.limits, numbers: numbers)
    }
}

extension LiquidObject {
    /// Converts a JSON object into a render context, preserving member order.
    ///
    /// This is the JSON context path for every `LiquidEngine` entry point: convert
    /// once, then reuse the object for any number of renders.
    /// - Parameters:
    ///   - json: The JSON object.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError`` naming the JSON Pointer of a rejected number,
    ///   or `CancellationError`.
    public init(_ json: JSONObject, numbers: LiquidJSONNumberPolicy = .standard) throws {
        guard case .object(let object) = try LiquidJSONConversion.value(.object(json), limits: .balanced, numbers: numbers) else {
            preconditionFailure("A JSON object converts to a Liquid object")
        }
        self = object
    }

    /// Encodes a model whose JSON form is an object and converts it into a render context.
    ///
    /// - Parameters:
    ///   - value: The model to encode; it must encode as a JSON object.
    ///   - options: Swift-JSON coding options, including limits and date strategy.
    ///   - numbers: The number conversion policy.
    /// - Throws: ``LiquidJSONError`` (also when the model does not encode as an
    ///   object), the model's `EncodingError`, or `CancellationError`.
    public init(encoding value: some Encodable, options: JSONCodingOptions = .init(),
                numbers: LiquidJSONNumberPolicy = .standard) throws {
        guard case .object(let object) = try LiquidValue(encoding: value, options: options, numbers: numbers) else {
            throw LiquidJSONError(byteOffset: 0, message: "Encoded value is not an object", pointer: "")
        }
        self = object
    }
}

extension LiquidSystemEnvironment {
    /// Admits a JSON object as resident roots, one ``LiquidSystemValue/ordinary(_:)``
    /// root per member, in member order.
    ///
    /// Each member is converted once and held as an ordinary value, so admission
    /// counts each JSON value once and no decoration wrappers are allocated. Use
    /// ``Limits/site`` for site-sized data.
    /// - Parameters:
    ///   - json: The JSON object whose members become roots.
    ///   - numbers: The number conversion policy.
    ///   - limits: Independent finite construction capacities.
    /// - Throws: ``LiquidJSONError`` naming the JSON Pointer of a rejected number,
    ///   ``AdmissionError``, or `CancellationError`.
    public init(_ json: JSONObject, numbers: LiquidJSONNumberPolicy = .standard, limits: Limits = .default) throws {
        let object = try LiquidObject(json, numbers: numbers)
        try self.init(object.entries.map { .init($0.key, .ordinary($0.value)) }, limits: limits)
    }
}

extension JSON {
    /// Converts a Liquid value to JSON, preserving object entry order.
    ///
    /// Integers become exact JSON integers. Floating-point values use Swift's
    /// shortest round-trip spelling.
    /// - Parameters:
    ///   - value: The Liquid value.
    ///   - limits: Swift-JSON limits for the constructed numbers and objects.
    /// - Throws: ``LiquidJSONError`` naming the JSON Pointer of a non-finite
    ///   `Double` or of a value that exceeds the limits.
    public init(_ value: LiquidValue, limits: JSONLimits = .balanced) throws {
        self = try LiquidJSONConversion.json(value, limits: limits)
    }
}

/// Iterative conversions, so caller-supplied depth never reaches the thread stack.
enum LiquidJSONConversion {
    private enum Frame {
        case array([JSON], Int, [LiquidValue])
        case object([JSONMember], Int, [LiquidObject.Entry])
        var token: String {
            switch self {
            case .array(_, let index, _): String(index)
            case .object(let members, let index, _): members[index].key.string
            }
        }
    }

    /// An integer with its decimal spelling retained, so preserved-style writers print
    /// `40` rather than the normalized `4e1`.
    static func integerNumber(_ value: some BinaryInteger, limits: JSONLimits = .balanced) throws -> JSONNumber {
        try JSONNumber(parsing: String(value), limits: limits)
    }

    static func pointer(_ tokens: some Sequence<String>) -> String {
        tokens.map { "/" + $0.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1") }.joined()
    }

    static func value(_ root: JSON, limits: JSONLimits, numbers: LiquidJSONNumberPolicy) throws -> LiquidValue {
        var frames: [Frame] = []
        var next: JSON? = root
        var done: LiquidValue?
        while true {
            if let json = next {
                next = nil
                switch json {
                case .null: done = .null
                case .boolean(let value): done = .bool(value)
                case .string(let value): done = .string(value)
                case .number(let number):
                    do { done = try scalar(number, limits: limits, numbers: numbers) }
                    catch let failure as JSONFailure where failure.category.rawValue == "cancellation" { throw CancellationError() }
                    catch let failure as JSONFailure { throw LiquidJSONError(failure, pointer: pointer(frames.map(\.token))) }
                case .array(let values):
                    try Task.checkCancellation()
                    if values.isEmpty { done = .array([]) }
                    else { frames.append(.array(values, 0, [])); next = values[0]; continue }
                case .object(let object):
                    try Task.checkCancellation()
                    let members = object.members
                    if members.isEmpty { done = .object(.init()) }
                    else { frames.append(.object(members, 0, [])); next = members[0].value; continue }
                }
            }
            guard let child = done else { preconditionFailure("JSON conversion produced no value") }
            done = nil
            guard let frame = frames.popLast() else { return child }
            switch consume frame {
            case .array(let values, let index, var built):
                built.append(child)
                if index + 1 < values.count { frames.append(.array(values, index + 1, built)); next = values[index + 1] }
                else { done = .array(built) }
            case .object(let members, let index, var built):
                built.append(.init(members[index].key.string, child))
                if index + 1 < members.count { frames.append(.object(members, index + 1, built)); next = members[index + 1].value }
                else { done = .object(.init(built)) }
            }
        }
    }

    /// Applies the number rule. A spelling without `.`, `e` or `E` is an integer.
    static func scalar(_ number: JSONNumber, limits: JSONLimits, numbers: LiquidJSONNumberPolicy) throws -> LiquidValue {
        let isInteger = number.originalLexeme.map { !$0.utf8.contains { $0 == 46 || $0 == 101 || $0 == 69 } }
            ?? (!floatingPointMark(number) && number.isInteger)
        guard isInteger else {
            // Swift-JSON keeps one zero identity; the spelling keeps the sign of -0.0, as in 3.0.
            if number.isZero, number.originalLexeme?.utf8.first == 45 { return .number(-0.0) }
            let double = try number.doubleValue(policy: .rounded, limits: limits)
            if numbers.rule == .shortestRoundTrip, try JSONNumber.fromFiniteDouble(double, limits: limits) != number {
                throw JSONFailure(.conversion, code: .inexactConversion)
            }
            return .number(double)
        }
        do { return .integer(try number.integer(as: Int64.self, limits: limits)) }
        catch let failure as JSONFailure where failure.code == .inexactConversion && numbers.rule == .nearestDouble {
            return .number(try number.doubleValue(policy: .rounded, limits: limits))
        }
    }

    private enum Pending {
        case array([LiquidValue], Int, [JSON])
        case object([LiquidObject.Entry], Int, [JSONMember])
        var token: String {
            switch self {
            case .array(_, let index, _): String(index)
            case .object(let entries, let index, _): entries[index].key
            }
        }
    }

    static func json(_ root: LiquidValue, limits: JSONLimits) throws -> JSON {
        var frames: [Pending] = []
        var next: LiquidValue? = root
        var done: JSON?
        while true {
            do {
                if let value = next {
                    next = nil
                    switch value {
                    case .null: done = .null
                    case .bool(let value): done = .boolean(value)
                    case .string(let value): done = .string(value)
                    case .integer(let value): done = .number(try integerNumber(value, limits: limits))
                    case .number(let value):
                        guard value.isFinite else {
                            throw LiquidJSONError(byteOffset: 0, message: "Number is not finite", pointer: pointer(frames.map(\.token)))
                        }
                        done = .number(try JSONNumber.fromFiniteDouble(value, limits: limits))
                    case .array(let values):
                        try Task.checkCancellation()
                        if values.isEmpty { done = .array([]) }
                        else { frames.append(.array(values, 0, [])); next = values[0]; continue }
                    case .object(let object):
                        try Task.checkCancellation()
                        let entries = object.entries
                        if entries.isEmpty { done = .object(try JSONObject(limits: limits)) }
                        else { frames.append(.object(entries, 0, [])); next = entries[0].value; continue }
                    }
                }
                guard let child = done else { preconditionFailure("JSON conversion produced no value") }
                done = nil
                guard let frame = frames.popLast() else { return child }
                switch consume frame {
                case .array(let values, let index, var built):
                    built.append(child)
                    if index + 1 < values.count { frames.append(.array(values, index + 1, built)); next = values[index + 1] }
                    else { done = .array(built) }
                case .object(let entries, let index, var built):
                    built.append(JSONMember(entries[index].key, value: child))
                    if index + 1 < entries.count { frames.append(.object(entries, index + 1, built)); next = entries[index + 1].value }
                    else { done = .object(try JSONObject(members: built, limits: limits)) }
                }
            } catch let failure as JSONFailure where failure.category.rawValue == "cancellation" {
                throw CancellationError()
            } catch let failure as JSONFailure {
                throw LiquidJSONError(failure, pointer: pointer(frames.map(\.token)))
            }
        }
    }
}

// Swift-JSON 2 reports cancellation as a JSONFailure whose category is
// `cancellation`; 1.x has no such case and throws CancellationError itself. The raw
// value compiles against both majors.
//
// Swift-JSON 2 encodes a Double without a lexeme and marks it with
// `JSONNumber.isFloatingPoint`; 1.x keeps the lexeme and has no mark. The
// protocol default answers false on 1.x, where the lexeme path decides; on 2.x
// JSONNumber's own property is the witness, so Double 2.0 stays a float.
protocol LiquidFloatingPointMark { var isFloatingPoint: Bool { get } }
extension LiquidFloatingPointMark { var isFloatingPoint: Bool { false } }
extension JSONNumber: LiquidFloatingPointMark {}
@inline(__always) private func floatingPointMark<N: LiquidFloatingPointMark>(_ number: N) -> Bool { number.isFloatingPoint }
