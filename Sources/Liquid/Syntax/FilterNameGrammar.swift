// SPDX-License-Identifier: Apache-2.0

// Shared filter-name grammar, independent of a document lexer.
// It describes a prefix of already admitted original UTF-8 bytes; it does
// not mint an executable payload, perform recovery or choose an AST route.
// Registration and the bounded source reader share this byte grammar.
enum SOFilterNameGrammar {
    struct Prefix {
        let byteCount: Int
        let reservedKeyword: String?
    }

    // The byte collection must start at a validated scalar boundary. Every
    // inspected byte, including a hyphen lookahead and a stopping byte,
    // is charged by the caller. Registration can use String.UTF8View;
    // a source reader can use its owned bounded byte slice.
    static func scan<Bytes: Collection>(
        _ bytes: Bytes, charge: () throws -> Void
    ) rethrows -> Prefix? where Bytes.Element == UInt8 {
        var index = bytes.startIndex
        guard index != bytes.endIndex else { return nil }
        try charge()
        guard identifierStart(bytes[index]) else { return nil }
        index = bytes.index(after: index)
        var count = 1

        while index != bytes.endIndex {
            try charge()
            let byte = bytes[index]
            if byte == 63 { // one terminal predicate suffix
                index = bytes.index(after: index)
                count += 1
                break
            }
            if byte == 45 {
                let next = bytes.index(after: index)
                guard next != bytes.endIndex else { break }
                try charge()
                guard identifierStart(bytes[next]) else { break }
            } else if !identifierStart(byte) && !(48...57).contains(byte) {
                break
            }
            index = bytes.index(after: index)
            count += 1
        }

        // All reserved spellings are short ASCII identifiers. Do not copy
        // or rescan an arbitrarily large admitted identifier for classification.
        let keyword: String?
        if count <= 11 {
            let spelling = String(decoding: bytes[..<index], as: UTF8.self)
            keyword = spelling == "raw" ? nil : headerKeyword(spelling)
        } else {
            keyword = nil
        }
        return Prefix(byteCount: count, reservedKeyword: keyword)
    }

    // Configuration registration is synchronous, does not render or parse
    // a source document, and retains the old exact-name admission behavior
    // even when the calling task is cancelled. Actual source parsing uses
    // the same scanner with its invocation-owned cancellable work charge.
    static func admitsCompleteName(_ name: String) -> Bool {
        guard let prefix = scan(name.utf8, charge: {}) else { return false }
        return prefix.reservedKeyword == nil && prefix.byteCount == name.utf8.count
    }

    static func identifierStart(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || byte == 95 || byte >= 128
    }

    // Exact reserved-token presentation for tag/header contexts. Filter
    // context additionally admits raw. Neither context grants tag ownership.
    static func headerKeyword(_ spelling: String) -> String? {
        switch spelling {
        case "elseif", "else_if": return "elsif"
        case "if", "in", "is", "or", "and", "for", "raw", "case", "echo", "else",
             "when", "with", "break", "cycle", "elsif", "empty", "endif", "assign",
             "endfor", "endraw", "liquid", "render", "unless", "capture", "comment",
             "endcase", "include", "contains", "continue", "endblock", "endmacro",
             "tablerow", "decrement", "endliquid", "endunless", "increment",
             "endcapture", "endcomment", "endtablerow":
            return spelling
        default: return nil
        }
    }
}
