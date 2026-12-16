// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  HTMLEscape.swift
//  LiquidUtilities
//
//  HTML escaping utilities for security
//

import Foundation

internal enum HTMLEscape {

    // Escaping works on UTF-8 bytes, like Ruby's `CGI.escapeHTML` and Liquid's
    // `escape_once` regular expression. Every escaped character is ASCII, and UTF-8
    // never uses an ASCII byte inside a multi-byte sequence, so a combining mark after
    // `"`, `'`, `<`, `>` or `&` cannot hide that character from the escaper.
    private static func replacement(for byte: UInt8) -> StaticString? {
        switch byte {
        case UInt8(ascii: "&"): "&amp;"
        case UInt8(ascii: "<"): "&lt;"
        case UInt8(ascii: ">"): "&gt;"
        case UInt8(ascii: "\""): "&quot;"
        case UInt8(ascii: "'"): "&#39;"
        default: nil
        }
    }

    private static func append(_ text: StaticString, to output: inout [UInt8]) {
        text.withUTF8Buffer { output.append(contentsOf: $0) }
    }

    internal static func escape(_ string: String) -> String {
        var string = string
        return string.withUTF8 { bytes in
            guard let first = bytes.firstIndex(where: { replacement(for: $0) != nil }) else {
                return String(decoding: bytes, as: UTF8.self)
            }
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count + 16)
            output.append(contentsOf: bytes[..<first])
            for byte in bytes[first...] {
                if let text = replacement(for: byte) { append(text, to: &output) } else { output.append(byte) }
            }
            return String(decoding: output, as: UTF8.self)
        }
    }

    /// Escapes like `escape`, but keeps `&` when it starts an entity that Shopify
    /// Liquid leaves alone: `&` + ASCII letters + `;` or `&#` + ASCII digits + `;`.
    internal static func escapeOnce(_ string: String) -> String {
        var string = string
        return string.withUTF8 { bytes in
            guard bytes.contains(where: { replacement(for: $0) != nil }) else {
                return String(decoding: bytes, as: UTF8.self)
            }
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count + 16)
            var index = bytes.startIndex
            while index < bytes.endIndex {
                let byte = bytes[index]
                if byte == UInt8(ascii: "&"), entityEnd(in: bytes, after: index) != nil {
                    output.append(byte)
                } else if let text = replacement(for: byte) {
                    append(text, to: &output)
                } else {
                    output.append(byte)
                }
                index += 1
            }
            return String(decoding: output, as: UTF8.self)
        }
    }

    /// The index of the `;` that closes an entity starting at the `&` at `start`.
    private static func entityEnd(in bytes: UnsafeBufferPointer<UInt8>, after start: Int) -> Int? {
        var index = start + 1
        guard index < bytes.endIndex else { return nil }
        let numeric = bytes[index] == UInt8(ascii: "#")
        if numeric { index += 1 }
        let bodyStart = index
        while index < bytes.endIndex {
            let byte = bytes[index]
            let admitted = numeric ? (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
                : ((byte | 0x20) >= UInt8(ascii: "a") && (byte | 0x20) <= UInt8(ascii: "z"))
            guard admitted else { break }
            index += 1
        }
        guard index > bodyStart, index < bytes.endIndex, bytes[index] == UInt8(ascii: ";") else { return nil }
        return index
    }

    internal static func escapeAttribute(_ string: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(string.count * 2)

        for char in string {
            switch char {
            case "&":
                escaped.append("&amp;")
            case "<":
                escaped.append("&lt;")
            case ">":
                escaped.append("&gt;")
            case "\"":
                escaped.append("&quot;")
            case "'":
                escaped.append("&#39;")
            case "/":
                escaped.append("&#47;")
            case "=":
                escaped.append("&#61;")
            case "`":
                escaped.append("&#96;")
            case "\n":
                escaped.append("&#10;")
            case "\r":
                escaped.append("&#13;")
            case "\t":
                escaped.append("&#9;")
            default:
                // Escape non-ASCII characters as well for safety
                if char.isASCII {
                    escaped.append(char)
                } else {
                    let scalar = String(char).unicodeScalars.first!
                    escaped.append("&#\(scalar.value);")
                }
            }
        }

        return escaped
    }

    internal static func escapeJavaScript(_ string: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(string.count * 2)

        for char in string {
            switch char {
            case "\\":
                escaped.append("\\\\")
            case "\"":
                escaped.append("\\\"")
            case "'":
                escaped.append("\\'")
            case "\n":
                escaped.append("\\n")
            case "\r":
                escaped.append("\\r")
            case "\t":
                escaped.append("\\t")
            case "\u{2028}": // Line separator
                escaped.append("\\u2028")
            case "\u{2029}": // Paragraph separator
                escaped.append("\\u2029")
            case "<":
                // Escape < to prevent </script> injection
                escaped.append("\\u003C")
            case ">":
                escaped.append("\\u003E")
            case "/":
                escaped.append("\\/")
            default:
                escaped.append(char)
            }
        }

        return escaped
    }

    internal static func escapeURL(_ string: String) -> String {
        return string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? string
    }

    internal static func containsDangerousHTML(_ string: String) -> Bool {
        let dangerousPatterns = [
            "<script",
            "</script",
            "javascript:",
            "onerror=",
            "onload=",
            "onclick=",
            "onmouseover=",
            "<iframe",
            "<object",
            "<embed",
            "<link",
            "<meta",
            "vbscript:",
            "data:text/html"
        ]

        let lowercased = string.lowercased()
        for pattern in dangerousPatterns {
            if lowercased.contains(pattern) {
                return true
            }
        }

        return false
    }
}

internal protocol HTMLEscapable {
    var htmlEscaped: String { get }
}

extension String: HTMLEscapable {
    internal var htmlEscaped: String {
        return HTMLEscape.escape(self)
    }
}

extension Substring: HTMLEscapable {
    internal var htmlEscaped: String {
        return HTMLEscape.escape(String(self))
    }
}

internal struct SafeHTML: Sendable {
    internal let value: String

    internal init(_ value: String) {
        self.value = value
    }

    internal init(unsafe value: String) {
        // In production, you might want to validate or sanitize here
        self.value = value
    }
}
