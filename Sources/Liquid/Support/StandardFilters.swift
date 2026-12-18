// SPDX-License-Identifier: Apache-2.0
// Shopify Liquid 5.14.0 StandardFilters public surface.
internal let standardFilterNames: Set<String> = [
    "abs", "append", "at_least", "at_most", "base64_decode", "base64_encode",
    "base64_url_safe_decode", "base64_url_safe_encode", "capitalize", "ceil",
    "compact", "concat", "date", "default", "divided_by", "downcase", "escape",
    "escape_once", "find", "find_index", "first", "floor", "h", "has", "join",
    "last", "lstrip", "map", "minus", "modulo", "newline_to_br", "plus", "prepend",
    "reject", "remove", "remove_first", "remove_last", "replace", "replace_first",
    "replace_last", "reverse", "round", "rstrip", "size", "slice", "sort",
    "sort_natural", "split", "squish", "strip", "strip_html", "strip_newlines",
    "sum", "times", "truncate", "truncatewords", "uniq", "upcase", "url_decode",
    "url_encode", "where"
]

// These pinned Shopify filters coerce their input with Liquid::Utils.to_s.
internal let stringInspectingFilterNames: Set<String> = [
    "upcase", "downcase", "capitalize", "strip", "lstrip", "rstrip",
    "escape", "escape_once", "url_encode", "url_decode", "base64_encode",
    "base64_url_safe_encode", "truncate", "truncatewords", "split", "strip_html",
    "strip_newlines", "newline_to_br", "replace", "replace_first", "replace_last",
    "remove", "remove_first", "remove_last", "append", "prepend", "squish"
]
