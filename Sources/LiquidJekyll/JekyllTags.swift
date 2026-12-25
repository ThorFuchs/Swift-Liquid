// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import Liquid
import SwiftHighlight

/// Jekyll 4.4.1's tags (MIT, Copyright (c) 2008-present Tom Preston-Werner and Jekyll
/// contributors) on the public tag API.
///
/// The host supplies the site: include sources as templates named by their site path
/// (`_includes/greet.html`, `docs/snippet.html`), and `site.pages`, `site.posts`,
/// `site.documents` and `site.static_files` in the context with each item's `path`
/// (relative to the site source) and `url`.
enum JekyllTags {
    static let includesDirectory = "_includes"

    static var all: [LiquidTagDefinition] { [include, includeRelative, link, postURL, highlight] }

    /// `VALID_FILENAME_CHARS` and `INVALID_SEQUENCES` of `Jekyll::Tags::IncludeTag`.
    static func validate(_ file: String) throws {
        var previousDotOrSlash = false
        for byte in file.utf8 {
            let dotOrSlash = byte == 46 || byte == 47
            if dotOrSlash && previousDotOrSlash || !isValidFileByte(byte) {
                throw LiquidTagFailure("Invalid syntax for include tag. File contains invalid characters or sequences: \(file)")
            }
            previousDotOrSlash = dotOrSlash
        }
        if file.isEmpty { throw LiquidTagFailure("Invalid syntax for include tag: a file name is required") }
    }

    static func isValidFileByte(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
            || "_/.-()+~#@".utf8.contains(byte)
    }

    /// `{% include file param=value %}`: the parameters are visible as `include.*`, and
    /// the included file shares the caller's scope, so its assignments stay visible.
    static let include = LiquidTag.inline("include", markup: .partialReference) { call in
        guard let name = call.partialName else { throw LiquidTagFailure("Invalid syntax for include tag: a file name is required") }
        try validate(name)
        return try await call.renderPartial(includesDirectory + "/" + name, assigning: parameters(call), scope: .shared)
    }

    /// `{% include_relative file %}`, relative to the directory of `page.path`.
    static let includeRelative = LiquidTag.inline("include_relative", markup: .partialReference) { call in
        guard let name = call.partialName else {
            throw LiquidTagFailure("Invalid syntax for include_relative tag: a file name is required")
        }
        try validate(name)
        let pagePath = RubyValues.toS(try await call.context.value(at: ["page", "path"]))
        let directory = pagePath.split(separator: "/", omittingEmptySubsequences: false).dropLast().joined(separator: "/")
        let path = directory.isEmpty ? name : directory + "/" + name
        return try await call.renderPartial(path, assigning: parameters(call), scope: .shared)
    }

    static func parameters(_ call: LiquidTagCall) -> LiquidObject {
        call.arguments.named.entries.isEmpty ? [:] : ["include": .object(call.arguments.named)]
    }

    /// The site items the host lists, as `(path, url)` pairs.
    static func siteItems(_ context: LiquidFilterContext, _ lists: [String]) async throws -> [(path: String, url: String)] {
        var items: [(String, String)] = []
        for list in lists {
            for item in try await context.value(at: ["site", list]).arrayValue ?? [] {
                guard case .object(let object) = item, let path = object["path"], let url = object["url"] else { continue }
                items.append((RubyValues.toS(path), RubyValues.toS(url)))
            }
        }
        return items
    }

    /// Renders `{{ expression }}` parts of tag markup, like Jekyll renders the `link` path.
    static func interpolate(_ markup: String, _ context: LiquidFilterContext) async throws -> String {
        var result = ""
        var rest = Substring(markup)
        while let open = rest.range(of: "{{") {
            guard let close = rest[open.upperBound...].range(of: "}}") else { break }
            result += rest[..<open.lowerBound]
            let source = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            result += RubyValues.toS(try await context.evaluate(try context.prepareExpression(source)))
            rest = rest[close.upperBound...]
        }
        return result + rest
    }

    static func relativeURL(_ url: String, _ context: LiquidFilterContext) async throws -> String {
        JekyllFilters.relative(url, baseurl: try await JekyllFilters.siteSetting("baseurl", context))
    }

    /// `{% link path %}`: the URL of the page, document or static file at `path`.
    static let link = LiquidTag.inline("link", markup: .raw) { call in
        let path = try await interpolate(call.markup.trimmingCharacters(in: .whitespaces), call.context)
        let items = try await siteItems(call.context, ["pages", "documents", "posts", "static_files"])
        guard let item = items.first(where: { $0.path == path || $0.path == "/" + path }) else {
            throw LiquidTagFailure("Could not find document '\(path)' in tag 'link'.")
        }
        return try await relativeURL(item.url, call.context)
    }

    /// `{% post_url name %}`: `name` is `[dir/]YYYY-MM-DD-slug`, matched against
    /// `_posts/[dir/]` and `[dir/]_posts/`.
    static let postURL = LiquidTag.inline("post_url", markup: .raw) { call in
        let name = call.markup.trimmingCharacters(in: .whitespaces)
        let slash = name.lastIndex(of: "/")
        let directory = slash.map { String(name[...$0]) } ?? ""
        let base = slash.map { String(name[name.index(after: $0)...]) } ?? name
        let candidates = ["_posts/" + directory + base, directory + "_posts/" + base]
        for item in try await siteItems(call.context, ["posts"]) {
            guard let dot = item.path.lastIndex(of: "."), !item.path[item.path.index(after: dot)...].isEmpty else { continue }
            let stem = String(item.path[..<dot])
            if candidates.contains(stem) { return try await relativeURL(item.url, call.context) }
        }
        throw LiquidTagFailure("Could not find post \"\(name)\" in tag 'post_url'.")
    }

    struct HighlightOptions {
        var language: String
        var lineNumbers = false
        var markedLines: Set<Int> = []
    }

    /// `Jekyll::Tags::HighlightBlock::SYNTAX` and `parse_options`.
    static func highlightOptions(_ markup: String) throws -> HighlightOptions {
        let text = markup.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = text.firstIndex { $0.isWhitespace } ?? text.endIndex
        let language = String(text[..<end])
        let languageBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.+#_-".utf8)
        guard !language.isEmpty, language.utf8.allSatisfy(languageBytes.contains) else {
            throw LiquidTagFailure("Syntax Error in tag 'highlight' while parsing the following markup: \(markup)")
        }
        var options = HighlightOptions(language: language.lowercased())
        var rest = Substring(text[end...])
        while true {
            rest = rest.drop { $0.isWhitespace }
            guard !rest.isEmpty else { break }
            let keyEnd = rest.firstIndex { !($0.isLetter || $0.isNumber || $0 == "_") } ?? rest.endIndex
            let key = String(rest[..<keyEnd])
            guard !key.isEmpty else {
                throw LiquidTagFailure("Syntax Error in tag 'highlight' while parsing the following markup: \(markup)")
            }
            rest = rest[keyEnd...]
            var value: String?
            if rest.first == "=" {
                rest = rest.dropFirst()
                if rest.first == "\"" {
                    rest = rest.dropFirst()
                    guard let quote = rest.firstIndex(of: "\"") else {
                        throw LiquidTagFailure("Syntax Error in tag 'highlight' while parsing the following markup: \(markup)")
                    }
                    let list = rest[..<quote].split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
                    if key == "mark_lines" { options.markedLines = Set(list) }
                    value = String(rest[..<quote])
                    rest = rest[rest.index(after: quote)...]
                } else {
                    let valueEnd = rest.firstIndex { !($0.isLetter || $0.isNumber || $0 == "_") } ?? rest.endIndex
                    value = String(rest[..<valueEnd])
                    rest = rest[valueEnd...]
                }
            }
            if key == "linenos" { options.lineNumbers = value != "false" }
        }
        return options
    }

    /// `{% highlight lang [linenos] [mark_lines="1 2"] %}`: the Rouge markup of
    /// Jekyll 4.4.1 (`figure.highlight`, `HTMLTable`, `HTMLLineHighlighter`).
    static let highlight = LiquidTag.block("highlight", markup: .raw, body: .liquid) { call in
        let options = try highlightOptions(call.markup)
        var code = try await call.renderBody()
        while let first = code.unicodeScalars.first, first == "\n" || first == "\r" { code.unicodeScalars.removeFirst() }
        while let last = code.unicodeScalars.last, last == "\n" || last == "\r" { code.unicodeScalars.removeLast() }
        let tokens = RougeLanguages.names.contains(options.language)
            ? RougeHTML.tokens(code, language: options.language, highlighter: .shared)
            : (code.isEmpty ? [] : [RougeHTML.Token(text: code)])
        var formatted = options.markedLines.isEmpty ? RougeHTML.html(tokens) : RougeHTML.markedLines(tokens, marked: options.markedLines)
        if options.lineNumbers { formatted = RougeHTML.table(code: code, formatted: formatted) }
        if formatted.hasSuffix("\n") { formatted.removeLast() }
        let language = options.language
        return "<figure class=\"highlight\"><pre><code class=\"language-\(language.replacingOccurrences(of: "+", with: "-"))\""
            + " data-lang=\"\(language)\">" + formatted + "</code></pre></figure>"
    }
}
#endif
