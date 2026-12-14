// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON

extension LiquidValue {
    /// Reads a complete JSON document and preserves object member order.
    ///
    /// Forwards to `init(parsing:limits:numbers:)` with the standard number rule:
    /// integers outside `Int64` now throw instead of becoming `Double`. Nesting is
    /// capped at 128 levels by the balanced Swift-JSON limits.
    /// - Parameter json: UTF-8 JSON text.
    /// - Throws: ``LiquidJSONError`` for malformed or unsupported JSON.
    @available(*, deprecated, renamed: "init(parsing:)")
    public init(json: String) throws {
        try self.init(parsing: json)
    }
}

/// A JSON input error with its source location and, for values, a JSON Pointer.
public struct LiquidJSONError: Error, Sendable, CustomStringConvertible {
    /// The UTF-8 byte offset where reading failed, or 0 when the error concerns a value.
    public let byteOffset: Int
    /// A human-readable explanation.
    public let message: String
    /// The one-based line where reading failed, when known.
    public let line: Int?
    /// The one-based column, in Unicode scalars, where reading failed, when known.
    public let column: Int?
    /// The RFC 6901 JSON Pointer of the rejected value, when known.
    public let pointer: String?
    /// A formatted error message.
    public var description: String {
        if let pointer { return "JSON at \(pointer.isEmpty ? "root" : pointer): \(message)" }
        if let line, let column { return "JSON at byte \(byteOffset) (line \(line), column \(column)): \(message)" }
        return "JSON at byte \(byteOffset): \(message)"
    }

    init(byteOffset: Int, message: String, line: Int? = nil, column: Int? = nil, pointer: String? = nil) {
        self.byteOffset = byteOffset; self.message = message
        self.line = line; self.column = column; self.pointer = pointer
    }

    init(_ failure: JSONFailure, pointer: String?) {
        let location = failure.location
        func integer(_ value: UInt64?) -> Int? { value.flatMap { Int(exactly: $0) } }
        self.init(byteOffset: integer(location?.byteOffset) ?? 0, message: Self.message(failure),
                  line: integer(location?.line), column: integer(location?.column), pointer: pointer)
    }

    /// Adds the one-based line and Unicode scalar column of the byte offset.
    func located(in input: [UInt8]) -> Self {
        guard line == nil, byteOffset <= input.count else { return self }
        var line = 1, column = 1
        for byte in input[..<byteOffset] {
            if byte == 10 { line += 1; column = 1 }
            else if byte & 0xC0 != 0x80 { column += 1 }
        }
        return .init(byteOffset: byteOffset, message: message, line: line, column: column, pointer: pointer)
    }

    private static func message(_ failure: JSONFailure) -> String {
        switch failure.code {
        case .invalidSyntax: "Invalid JSON syntax"
        case .invalidUTF8: "Invalid UTF-8 or Unicode escape"
        case .duplicateKey: "Duplicate object key"
        case .unexpectedEOF: "Unexpected end of input"
        case .trailingData: "Trailing data"
        case .invalidNumber: "Invalid number"
        case .inexactConversion: "Number is outside the Liquid integer or finite Double range"
        case .limitExceeded, .counterOverflow:
            if let resource = failure.resource { "Exceeds the JSON limit for \(resource.metric) (\(resource.limit))" }
            else { "Exceeds a JSON limit" }
        default: "JSON \(failure.category.rawValue) failure: \(failure.code.rawValue)"
        }
    }
}
