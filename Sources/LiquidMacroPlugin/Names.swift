// SPDX-License-Identifier: Apache-2.0
//
// Name rules the macros check at compile time. They repeat the rules that `Liquid`
// enforces when a filter, tag or profile is created; `LiquidMacroTests` compares these
// copies with the runtime tables so they cannot drift apart.
#if Macros

enum LiquidNames {
    /// Shopify Liquid 5.14's standard filters, as in `Liquid/Support/StandardFilters.swift`.
    static let standardFilters: Set<String> = [
        "abs", "append", "at_least", "at_most", "base64_decode", "base64_encode",
        "base64_url_safe_decode", "base64_url_safe_encode", "capitalize", "ceil",
        "compact", "concat", "date", "default", "divided_by", "downcase", "escape",
        "escape_once", "find", "find_index", "first", "floor", "h", "has", "join",
        "last", "lstrip", "map", "minus", "modulo", "newline_to_br", "plus", "prepend",
        "reject", "remove", "remove_first", "remove_last", "replace", "replace_first",
        "replace_last", "reverse", "round", "rstrip", "size", "slice", "sort",
        "sort_natural", "split", "squish", "strip", "strip_html", "strip_newlines",
        "sum", "times", "truncate", "truncatewords", "uniq", "upcase", "url_decode",
        "url_encode", "where",
    ]

    /// The standard tags, as in `LiquidTag.standardNames`.
    static let standardTags: Set<String> = [
        "assign", "break", "capture", "case", "comment", "continue", "cycle", "decrement", "doc", "echo",
        "else", "elsif", "elseif", "else_if", "empty", "for", "if", "ifchanged", "include", "increment",
        "liquid", "raw", "render", "tablerow", "unless", "when",
    ]

    /// Spellings the filter-name grammar reserves (`SOFilterNameGrammar.headerKeyword`, without `raw`).
    static let reservedFilterSpellings: Set<String> = [
        "if", "in", "is", "or", "and", "for", "case", "echo", "else", "when", "with",
        "break", "cycle", "elsif", "empty", "endif", "elseif", "assign", "endfor", "endraw",
        "liquid", "render", "unless", "else_if", "capture", "comment", "endcase", "include",
        "contains", "continue", "endblock", "endmacro", "tablerow", "decrement", "endliquid",
        "endunless", "increment", "endcapture", "endcomment", "endtablerow",
    ]

    /// Profile names the core reserves for itself.
    static let reservedProfileNames: Set<String> = ["standard", "closedSystemV1", "layouts", "parts"]

    /// Converts a Swift identifier to Liquid's snake_case: `priceTag` becomes `price_tag`,
    /// `toJSON` becomes `to_json`, `htmlURL2` becomes `html_url2`.
    static func snakeCase(_ identifier: String) -> String {
        let characters = Array(identifier.trimmingBackticks)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character.isUppercase, index > 0 {
                let previous = characters[index - 1]
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let startsWord = previous.isLowercase || previous.isNumber
                    || (previous.isUppercase && (next?.isLowercase ?? false))
                if startsWord, previous != "_" { result.append("_") }
            }
            result.append(contentsOf: character.lowercased())
        }
        return result
    }

    /// The filter grammar of `SOFilterNameGrammar.admitsCompleteName`, for ASCII names:
    /// an identifier start, then letters, digits, `_` or a `-` before an identifier start,
    /// and at most one terminal `?`.
    static func isValidFilterName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, identifierStart(first), !reservedFilterSpellings.contains(name) else { return false }
        var index = 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 63 { return index == bytes.count - 1 }
            if byte == 45 {
                guard index + 1 < bytes.count, identifierStart(bytes[index + 1]) else { return false }
            } else if !identifierStart(byte) && !(48...57).contains(byte) {
                return false
            }
            index += 1
        }
        return true
    }

    /// The tag rule of `LiquidTag.validated`: a lowercase identifier of at most 128 bytes
    /// that does not start with `end`.
    static func isValidTagName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, (97...122).contains(first) || first == 95, bytes.count <= 128 else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 } && !name.hasPrefix("end")
    }

    /// The component rule of `LiquidExtensionProfile`: dot-separated lowercase segments.
    static func isValidProfileName(_ name: String) -> Bool {
        guard !reservedProfileNames.contains(name), !name.isEmpty, name.utf8.count <= 128 else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { segment in
            guard let first = segment.utf8.first, (97...122).contains(first) else { return false }
            return segment.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45 }
        }
    }

    private static func identifierStart(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
    }
}

extension String {
    var trimmingBackticks: String {
        hasPrefix("`") && hasSuffix("`") && count >= 2 ? String(dropFirst().dropLast()) : self
    }
}
#endif
