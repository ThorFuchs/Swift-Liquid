// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import SwiftGFM
import SwiftHighlight

/// Renders Markdown the way GitHub Pages' `CommonMarkGhPages` converter does
/// (jekyll-commonmark-ghpages 0.5.1 over commonmarker 0.23.12).
///
/// The converter parses with cmark-gfm and writes HTML with commonmarker's Ruby
/// `HtmlRenderer`, which differs from cmark-gfm's C renderer in a few places. This type
/// parses with Swift-GFM (the same cmark-gfm) and writes HTML from the syntax tree with
/// the Ruby renderer's rules, including the converter's header IDs and fenced-code
/// highlighting. Highlighted code uses Swift-Highlight with Rouge classes, so the markup
/// and the stylesheet classes match, not the exact token boundaries (ADR-0002, decisions 5
/// and 6).
struct JekyllMarkdown: Sendable {
    /// The configuration pages-gem applies for `markdown: GFM`.
    static let configuration = MarkdownConfiguration(
        extensions: [.table, .strikethrough, .autolink, .tagFilter],
        options: [.footnotes, .allowUnsafeHTML]
    )

    private let engine = MarkdownEngine(configuration: Self.configuration)
    private let highlighter: Highlighter

    init(highlighter: Highlighter = .shared) {
        self.highlighter = highlighter
    }

    /// Converts Markdown to HTML.
    func html(_ markdown: String) throws -> String {
        let document = try engine.parse(markdown)
        var writer = Writer(highlighter: highlighter)
        writer.document(document.root)
        return writer.output
    }
}

/// The Ruby renderer's state: one output stream and the flags it threads through nodes.
private struct Writer {
    let highlighter: Highlighter
    var output = ""
    var inTight = false
    var inPlain = false
    var alignments: [MarkdownTableAlignment] = []
    var columnIndex = 0
    var inHeader = false
    var needsCloseTableBody = false
    var footnoteIndex: Int?
    var writtenFootnoteIndex: Int?
    var headingIDs = MarkdownHeadingIDGenerator(style: .commonMarkGhPages)

    init(highlighter: Highlighter) {
        self.highlighter = highlighter
    }

    // MARK: Stream helpers (CommonMarker::Renderer)

    mutating func out(_ text: String) { output += text }

    /// `cr`: a newline unless the stream is empty or already ends with one.
    mutating func cr() {
        if !output.isEmpty && !output.hasSuffix("\n") { output += "\n" }
    }

    mutating func block(_ body: (inout Writer) -> Void) {
        cr()
        body(&self)
        cr()
    }

    mutating func children(of node: MarkdownNode) {
        let nodes = node.children
        for (index, child) in nodes.enumerated() {
            render(child, parent: node, isLast: index == nodes.count - 1)
        }
    }

    // MARK: Nodes

    mutating func document(_ root: MarkdownNode) {
        children(of: root)
        if writtenFootnoteIndex != nil { out("</ol>\n</section>\n") }
    }

    mutating func render(_ node: MarkdownNode, parent: MarkdownNode, isLast: Bool) {
        if inPlain {
            switch node.kind {
            case .text, .softBreak: break
            default:
                children(of: node)
                return
            }
        }
        switch node.kind {
        case .document:
            children(of: node)
        case .heading(let level):
            heading(node, level: level)
        case .paragraph:
            paragraph(node, parent: parent, isLast: isLast)
        case .list(let style, let tight):
            list(node, style: style, tight: tight)
        case .listItem:
            block { $0.out("<li>"); $0.children(of: node); $0.out("</li>") }
        case .taskListItem(_, let checked):
            let state = checked ? "checked=\"\" disabled=\"\"" : "disabled=\"\""
            block { $0.out("<li><input type=\"checkbox\" \(state) /> "); $0.children(of: node); $0.out("</li>") }
        case .blockQuote:
            block { $0.out("<blockquote>\n"); $0.children(of: node); $0.out("</blockquote>") }
        case .thematicBreak:
            block { $0.out("<hr />") }
        case .codeBlock(let literal, let info, _):
            codeBlock(literal: literal, info: info)
        case .htmlBlock(let literal):
            block { $0.out(Self.tagFilter(literal)) }
        case .htmlInline(let literal):
            out(Self.tagFilter(literal))
        case .customBlock, .customInline:
            children(of: node)
        case .text(let literal):
            out(Self.escapeHTML(literal))
        case .softBreak:
            out("\n")
        case .lineBreak:
            out("<br />\n")
        case .code(let literal):
            out("<code>" + Self.escapeHTML(literal) + "</code>")
        case .emphasis:
            out("<em>"); children(of: node); out("</em>")
        case .strong:
            if case .strong = parent.kind {
                children(of: node)
            } else {
                out("<strong>"); children(of: node); out("</strong>")
            }
        case .strikethrough:
            out("<del>"); children(of: node); out("</del>")
        case .link(let destination, let title):
            out("<a href=\"" + Self.escapeHref(destination) + "\"")
            if !title.isEmpty { out(" title=\"" + Self.escapeHTML(title) + "\"") }
            out(">"); children(of: node); out("</a>")
        case .image(let destination, let title):
            out("<img src=\"" + Self.escapeHref(destination) + "\"")
            let wasPlain = inPlain
            inPlain = true
            out(" alt=\""); children(of: node); out("\"")
            inPlain = wasPlain
            if !title.isEmpty { out(" title=\"" + Self.escapeHTML(title) + "\"") }
            out(" />")
        case .table(let alignments):
            self.alignments = alignments
            needsCloseTableBody = false
            out("<table>\n")
            children(of: node)
            if needsCloseTableBody { out("</tbody>\n") }
            out("</table>\n")
        case .tableRow(let isHeader):
            columnIndex = 0
            if isHeader {
                inHeader = true
                out("<thead>\n<tr>\n"); children(of: node); out("</tr>\n</thead>\n")
                inHeader = false
            } else {
                if !needsCloseTableBody {
                    needsCloseTableBody = true
                    out("<tbody>\n")
                }
                out("<tr>\n"); children(of: node); out("</tr>\n")
            }
        case .tableCell:
            let alignment = columnIndex < alignments.count ? alignments[columnIndex] : .none
            let attribute: String
            switch alignment {
            case .left: attribute = " align=\"left\""
            case .right: attribute = " align=\"right\""
            case .center: attribute = " align=\"center\""
            case .none: attribute = ""
            }
            out(inHeader ? "<th\(attribute)>" : "<td\(attribute)>")
            children(of: node)
            out(inHeader ? "</th>\n" : "</td>\n")
            columnIndex += 1
        case .footnoteReference(let literal):
            out("<sup class=\"footnote-ref\"><a href=\"#fn\(literal)\" id=\"fnref\(literal)\">\(literal)</a></sup>")
        case .footnoteDefinition:
            if footnoteIndex == nil {
                out("<section class=\"footnotes\">\n<ol>\n")
                footnoteIndex = 0
            }
            footnoteIndex! += 1
            out("<li id=\"fn\(footnoteIndex!)\">\n")
            children(of: node)
            if footnoteBackReference() { out("\n") }
            out("</li>\n")
        }
    }

    mutating func heading(_ node: MarkdownNode, level: Int) {
        // jekyll-commonmark-ghpages renders the children first and derives the ID from them.
        let saved = output
        output = ""
        children(of: node)
        let content = output
        output = saved
        let id = headingIDs.id(for: content)
        block { $0.out("<h\(level) id=\"\(id)\">" + content + "</h\(level)>") }
    }

    mutating func paragraph(_ node: MarkdownNode, parent: MarkdownNode, isLast: Bool) {
        if inTight, !Self.isBlockQuote(parent) {
            children(of: node)
            return
        }
        block {
            $0.out("<p>")
            $0.children(of: node)
            if case .footnoteDefinition = parent.kind, isLast {
                $0.out(" ")
                _ = $0.footnoteBackReference()
            }
            $0.out("</p>")
        }
    }

    mutating func list(_ node: MarkdownNode, style: MarkdownListStyle, tight: Bool) {
        let wasTight = inTight
        inTight = tight
        block {
            switch style {
            case .bullet:
                $0.out("<ul>\n"); $0.children(of: node); $0.out("</ul>")
            case .ordered(let start, _):
                $0.out(start == 1 ? "<ol>\n" : "<ol start=\"\(start)\">\n")
                $0.children(of: node)
                $0.out("</ol>")
            }
        }
        inTight = wasTight
    }

    /// jekyll-commonmark-ghpages `code_block`: Rouge-highlighted when Rouge knows the
    /// language, otherwise commonmarker's plain block without a surrounding `block`.
    mutating func codeBlock(literal: String, info: String) {
        let language = Self.fenceLanguage(info)
        if let language, RougeLanguages.names.contains(language) {
            block {
                $0.out("<div class=\"language-\(language) highlighter-rouge\">")
                $0.out("<div class=\"highlight\"><pre class=\"highlight\"><code>")
                $0.out($0.highlighted(literal, language: language))
                $0.out("</code></pre></div>")
                $0.out("</div>")
            }
            return
        }
        out("<pre><code")
        if let language { out(" class=\"language-\(language)\"") }
        out(">" + Self.escapeHTML(literal) + "</code></pre>")
    }

    /// Code with Rouge class spans, escaped like Rouge's HTML formatter (`&`, `<`, `>`).
    func highlighted(_ code: String, language: String) -> String {
        RougeHTML.html(RougeHTML.tokens(code, language: language, highlighter: highlighter))
    }

    mutating func footnoteBackReference() -> Bool {
        guard writtenFootnoteIndex != footnoteIndex, let footnoteIndex else { return false }
        writtenFootnoteIndex = footnoteIndex
        out("<a href=\"#fnref\(footnoteIndex)\" class=\"footnote-backref\">↩</a>")
        return true
    }

    // MARK: Helpers

    static func isBlockQuote(_ node: MarkdownNode) -> Bool {
        if case .blockQuote = node.kind { return true }
        return false
    }

    /// `fence_info.split(/[\s,]/)[0]`: nil for an empty info string, possibly empty otherwise.
    static func fenceLanguage(_ info: String) -> String? {
        guard !info.isEmpty else { return nil }
        let end = info.unicodeScalars.firstIndex { $0 == "," || $0.properties.isWhitespace && $0.isASCII } ?? info.unicodeScalars.endIndex
        return String(info.unicodeScalars[..<end])
    }

    /// houdini_escape_html0 with secure off: `&`, `<`, `>` and `"`.
    static func escapeHTML(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Rouge's `escape_special_html_chars`: `&`, `<` and `>`.
    static func escapeRouge(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// houdini_escape_href.
    static func escapeHref(_ url: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(url.utf8.count)
        for byte in url.utf8 {
            if hrefSafe(byte) {
                bytes.append(byte)
            } else if byte == UInt8(ascii: "&") {
                bytes.append(contentsOf: Array("&amp;".utf8))
            } else if byte == UInt8(ascii: "'") {
                bytes.append(contentsOf: Array("&#x27;".utf8))
            } else {
                bytes.append(contentsOf: [UInt8(ascii: "%"), hex[Int(byte >> 4)], hex[Int(byte & 0xF)]])
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func hrefSafe(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"):
            return true
        default:
            return Array("!#$%()*+,-./:;=?@_~".utf8).contains(byte)
        }
    }

    /// commonmarker's `tagfilter`: `<` of the nine filtered tag names becomes `&lt;`.
    static func tagFilter(_ html: String) -> String {
        let names = ["title", "textarea", "style", "xmp", "iframe", "noembed", "noframes", "script", "plaintext"]
        let bytes = Array(html.utf8)
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "<"), let length = names.lazy.compactMap({ matchTag($0, bytes, index + 1) }).first {
                result.append(contentsOf: Array("&lt;".utf8))
                result.append(contentsOf: bytes[(index + 1)..<(index + 1 + length)])
                index += 1 + length
                continue
            }
            result.append(bytes[index])
            index += 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// The length of `name` at `start`, ASCII case-insensitive, when followed by
    /// whitespace, `>` or `/>`.
    static func matchTag(_ name: String, _ bytes: [UInt8], _ start: Int) -> Int? {
        let name = Array(name.utf8)
        guard start + name.count <= bytes.count else { return nil }
        for (offset, expected) in name.enumerated() where bytes[start + offset] | 0x20 != expected {
            return nil
        }
        let next = start + name.count
        guard next < bytes.count else { return nil }
        switch bytes[next] {
        case UInt8(ascii: ">"), UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), 0x0B, 0x0C, UInt8(ascii: "\r"):
            return name.count
        case UInt8(ascii: "/"):
            return next + 1 < bytes.count && bytes[next + 1] == UInt8(ascii: ">") ? name.count : nil
        default:
            return nil
        }
    }
}
#endif
