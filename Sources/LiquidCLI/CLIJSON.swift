// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid

/// The CLI's JSON reading and writing, all through Swift-JSON.
enum CLIJSON {
    /// The limits applied to `--data` documents. The 8 MiB byte cap is enforced
    /// while reading; these limits bound depth, members and work inside it.
    static let dataLimits = JSONLimits.balanced

    /// Compact output: RFC 8785 canonical bytes. For the CLI's ASCII-key schemas
    /// these are the bytes 3.0 wrote (sorted keys, short escapes, unescaped `/`).
    static func compact(_ value: JSON) throws -> Data { try JSONCanonicalWriter().write(value) }

    /// Pretty output for documents: two-space indentation, keys in scalar order,
    /// integers in their decimal spelling (decision D11).
    static func pretty(_ value: JSON) throws -> Data {
        try JSONWriter(options: .init(indentation: 2, keyOrder: .scalar, numberStyle: .preserved)).write(value)
    }

    /// Converts the CLI's diagnostic dictionaries. Supports exactly the shapes
    /// `CLIDiagnostics.issue` builds.
    static func value(_ any: Any) throws -> JSON {
        switch any {
        case let string as String: return .string(string)
        case let bool as Bool: return .boolean(bool)
        case let int as Int: return .number(try JSONNumber(parsing: String(int)))
        case is NSNull: return .null
        case let object as [String: Any]:
            return .object(try JSONObject(members: try object.map { JSONMember($0.key, value: try value($0.value)) }))
        case let array as [Any]: return .array(try array.map(value))
        default: throw CLIJSONError(description: "Unsupported diagnostic value")
        }
    }

    static func strings(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }

    /// Parses `--data` text into a context object, optionally selecting the value
    /// at an RFC 6901 pointer. Errors name the input and carry line, column or pointer.
    static func context(_ text: String, path: String, pointer: String?) throws -> LiquidObject {
        let label = path == "-" ? "<stdin>" : path
        let root: LiquidValue
        do { root = try LiquidValue(parsing: text, limits: dataLimits) }
        catch let error as LiquidError where error.code == .invalidJSON { throw CLIInputError("\(label): \(error)") }
        var value = root
        if let pointer {
            let parsed = try JSONPointer(parsing: pointer)
            var reached = ""
            for token in parsed.tokens {
                let key = token.string
                switch value {
                case .object(let object):
                    guard let next = object[key] else {
                        throw CLIInputError("\(label): JSON at \(display(reached)): no member \(quoted(key)) for --data-pointer")
                    }
                    value = next
                case .array(let elements):
                    guard let index = arrayIndex(key), index < elements.count else {
                        throw CLIInputError("\(label): JSON at \(display(reached)): no element \(quoted(key)) for --data-pointer")
                    }
                    value = elements[index]
                default:
                    throw CLIInputError("\(label): JSON at \(display(reached)): a scalar has no member \(quoted(key)) for --data-pointer")
                }
                reached += "/" + key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
            }
        }
        guard case .object(let object) = value else {
            if pointer == nil { throw CLIInputError("JSON context root must be an object") }
            throw CLIInputError("\(label): JSON at \(display(pointer!)): --data-pointer must select an object")
        }
        return object
    }

    private static func display(_ pointer: String) -> String { pointer.isEmpty ? "root" : pointer }
    private static func quoted(_ token: String) -> String {
        (try? String(decoding: compact(.string(token)), as: UTF8.self)) ?? "token"
    }
    /// RFC 6901 array index: `0` or digits without a leading zero.
    private static func arrayIndex(_ token: String) -> Int? {
        guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }),
              token == "0" || token.utf8.first != 48 else { return nil }
        return Int(token)
    }
}

struct CLIJSONError: Error, CustomStringConvertible { let description: String }
