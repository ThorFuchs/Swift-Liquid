// SPDX-License-Identifier: Apache-2.0
#if Jekyll
/// The parts of `Addressable::URI#normalize` that Jekyll's URL filters depend on:
/// a lowercase scheme and host, dot segments removed from the path, and each component's
/// percent escapes normalized (unreserved bytes decoded, others uppercase, disallowed
/// bytes escaped). Host names are not converted to Punycode.
enum URLNormalizer {
    static let unreserved = JekyllFilters.unreserved
    static let subDelimiters = Set("!$&'()*+,;=".utf8)
    static let pathBytes = unreserved.union(subDelimiters).union(":@/".utf8)
    static let queryBytes = pathBytes.union("?".utf8)

    /// `Addressable::URI.parse(input).absolute?`: the text starts with a scheme.
    static func isAbsolute(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard let first = bytes.first, isLetter(first) else { return false }
        for byte in bytes.dropFirst() {
            if byte == 58 { return true }
            guard isLetter(byte) || (48...57).contains(byte) || byte == 43 || byte == 45 || byte == 46 else { return false }
        }
        return false
    }

    static func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }

    static func normalize(_ text: String) -> String {
        var rest = Substring(text)
        var scheme: String?
        if isAbsolute(text), let colon = rest.firstIndex(of: ":") {
            scheme = rest[..<colon].lowercased()
            rest = rest[rest.index(after: colon)...]
        }
        var fragment: Substring?
        if let hash = rest.firstIndex(of: "#") {
            fragment = rest[rest.index(after: hash)...]
            rest = rest[..<hash]
        }
        var query: Substring?
        if let mark = rest.firstIndex(of: "?") {
            query = rest[rest.index(after: mark)...]
            rest = rest[..<mark]
        }
        var authority: String?
        if rest.hasPrefix("//") {
            let afterSlashes = rest.dropFirst(2)
            let end = afterSlashes.firstIndex(of: "/") ?? afterSlashes.endIndex
            authority = normalizeAuthority(String(afterSlashes[..<end]), scheme: scheme)
            rest = afterSlashes[end...]
        }
        var path = component(String(rest), allowed: pathBytes)
        if authority != nil || path.hasPrefix("/") { path = removeDotSegments(path) }
        if authority != nil, path.isEmpty, scheme == "http" || scheme == "https" { path = "/" }
        var result = ""
        if let scheme { result += scheme + ":" }
        if let authority { result += "//" + authority }
        result += path
        if let query { result += "?" + component(String(query), allowed: queryBytes) }
        if let fragment { result += "#" + component(String(fragment), allowed: queryBytes) }
        return result
    }

    static func normalizeAuthority(_ authority: String, scheme: String?) -> String {
        var userinfo = ""
        var host = Substring(authority)
        if let at = host.lastIndex(of: "@") {
            userinfo = String(host[...at])
            host = host[host.index(after: at)...]
        }
        var port = ""
        if let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") {
            port = String(host[colon...])
            host = host[..<colon]
            if (scheme == "http" && port == ":80") || (scheme == "https" && port == ":443") || port == ":" { port = "" }
        }
        return userinfo + host.lowercased() + port
    }

    /// Normalizes percent escapes and escapes every byte outside `allowed`.
    static func component(_ text: String, allowed: Set<UInt8>) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        let bytes = Array(text.utf8)
        var result: [UInt8] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 37, index + 2 < bytes.count, let high = JekyllFilters.hexValue(bytes[index + 1]),
               let low = JekyllFilters.hexValue(bytes[index + 2]) {
                let decoded = high << 4 | low
                if unreserved.contains(decoded) { result.append(decoded) } else { result += [37, hex[Int(high)], hex[Int(low)]] }
                index += 3
                continue
            }
            if allowed.contains(byte) { result.append(byte) } else { result += [37, hex[Int(byte >> 4)], hex[Int(byte & 15)]] }
            index += 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// RFC 3986, section 5.2.4.
    static func removeDotSegments(_ path: String) -> String {
        var input = Substring(path)
        var output: [Substring] = []
        var result = ""
        while !input.isEmpty {
            if input.hasPrefix("../") { input = input.dropFirst(3) }
            else if input.hasPrefix("./") { input = input.dropFirst(2) }
            else if input.hasPrefix("/./") { input = input.dropFirst(2) }
            else if input == "/." { input = "/" }
            else if input.hasPrefix("/../") {
                input = input.dropFirst(3)
                if !output.isEmpty { output.removeLast() }
            } else if input == "/.." {
                input = "/"
                if !output.isEmpty { output.removeLast() }
            } else if input == "." || input == ".." {
                input = ""
            } else {
                let start = input.hasPrefix("/") ? input.index(after: input.startIndex) : input.startIndex
                let end = input[start...].firstIndex(of: "/") ?? input.endIndex
                output.append(input[..<end])
                input = input[end...]
            }
        }
        for segment in output { result += segment }
        return result
    }
}
#endif
