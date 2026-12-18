// SPDX-License-Identifier: Apache-2.0

// Byte-wise literal search on UTF-8. For valid Unicode text it finds the same
// matches as Foundation's `.literal` search, which compares code units without
// normalization: UTF-8 is self-synchronizing, so a byte match of a whole
// needle always begins and ends on scalar boundaries, and the same scalar
// sequence matches in UTF-8 exactly where it matches in UTF-16.

/// Replaces every non-overlapping occurrence of a non-empty `search`, scanning
/// left to right, like `replacingOccurrences(of:with:options: .literal)`.
internal func literalReplacingOccurrences(in text: String, of search: String, with replacement: String) -> String {
    precondition(!search.isEmpty)
    var text = text, search = search
    return text.withUTF8 { haystack in
        search.withUTF8 { needle in
            guard let first = firstLiteralMatch(haystack, needle, from: 0) else { return String(decoding: haystack, as: UTF8.self) }
            var result = ""
            result.reserveCapacity(haystack.count)
            var copied = 0
            var match: Int? = first
            while let start = match {
                result += String(decoding: UnsafeBufferPointer(rebasing: haystack[copied..<start]), as: UTF8.self)
                result += replacement
                copied = start + needle.count
                match = firstLiteralMatch(haystack, needle, from: copied)
            }
            result += String(decoding: UnsafeBufferPointer(rebasing: haystack[copied...]), as: UTF8.self)
            return result
        }
    }
}

/// Whether `text` contains the non-empty `search` as a literal substring.
internal func literalContains(_ text: String, _ search: String) -> Bool {
    guard !search.isEmpty else { return false }
    var text = text, search = search
    return text.withUTF8 { haystack in search.withUTF8 { firstLiteralMatch(haystack, $0, from: 0) != nil } }
}

private func firstLiteralMatch(_ haystack: UnsafeBufferPointer<UInt8>, _ needle: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
    let count = needle.count
    guard count > 0, haystack.count - start >= count else { return nil }
    let lead = needle[0]
    var index = start
    let last = haystack.count - count
    while index <= last {
        if haystack[index] == lead {
            var offset = 1
            while offset < count && haystack[index + offset] == needle[offset] { offset += 1 }
            if offset == count { return index }
        }
        index += 1
    }
    return nil
}
