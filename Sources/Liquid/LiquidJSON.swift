// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON

// Reads a Swift-JSON failure as a Liquid JSON input error (#99: one LiquidError).
enum LiquidJSONErrors {
    static func error(_ failure: JSONFailure, pointer: String?) -> LiquidError {
        let location = failure.location
        func integer(_ value: UInt64?) -> Int? { value.flatMap { Int(exactly: $0) } }
        return .invalidJSON(message: message(failure), byteOffset: integer(location?.byteOffset) ?? 0,
                            line: integer(location?.line), column: integer(location?.column), pointer: pointer)
    }

    /// Adds the one-based line and Unicode scalar column of the byte offset.
    static func located(_ error: LiquidError, in input: [UInt8]) -> LiquidError {
        guard error.line == nil, let byteOffset = error.jsonByteOffset, byteOffset <= input.count else { return error }
        var line = 1, column = 1
        for byte in input[..<byteOffset] {
            if byte == 10 { line += 1; column = 1 }
            else if byte & 0xC0 != 0x80 { column += 1 }
        }
        return .invalidJSON(message: error.message, byteOffset: byteOffset, line: line, column: column,
                            pointer: error.jsonPointer)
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
