// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import SwiftHighlight

/// Rouge's HTML formatters over Swift-Highlight tokens with Rouge class names.
///
/// The markup matches Rouge (`Formatters::HTML`, `HTMLLineHighlighter` and `HTMLTable`);
/// the token boundaries are Swift-Highlight's, so only the class vocabulary is shared
/// (ADR-0002, decision 6).
enum RougeHTML {
    struct Token: Equatable {
        var text: String
        var className: String?
    }

    /// The tokens of `code`, or one plain token when Swift-Highlight has no grammar.
    static func tokens(_ code: String, language: String, highlighter: Highlighter) -> [Token] {
        guard let name = highlighter.canonicalLanguageName(for: language.lowercased()),
              let result = try? highlighter.highlightStrict(code, as: name)
        else { return code.isEmpty ? [] : [Token(text: code, className: nil)] }
        let text = code as NSString
        var tokens: [Token] = []
        var position = 0
        for run in result.classRuns(.rouge) {
            if run.range.location > position {
                tokens.append(Token(text: text.substring(with: NSRange(location: position, length: run.range.location - position))))
            }
            tokens.append(Token(text: text.substring(with: run.range), className: run.className))
            position = run.range.location + run.range.length
        }
        if position < text.length { tokens.append(Token(text: text.substring(from: position))) }
        return tokens
    }

    /// `Rouge::Formatters::HTML`.
    static func html(_ tokens: [Token]) -> String {
        var html = ""
        for token in tokens {
            if let className = token.className {
                html += "<span class=\"\(className)\">" + escape(token.text) + "</span>"
            } else {
                html += escape(token.text)
            }
        }
        return html
    }

    /// Rouge's `token_lines`: the tokens split at line feeds, without the line feeds.
    static func lines(_ tokens: [Token]) -> [[Token]] {
        var lines: [[Token]] = [[]]
        for token in tokens {
            let parts = token.text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, part) in parts.enumerated() {
                if index > 0 { lines.append([]) }
                if !part.isEmpty { lines[lines.count - 1].append(Token(text: String(part), className: token.className)) }
            }
        }
        if lines.count > 1, lines[lines.count - 1].isEmpty { lines.removeLast() }
        return lines
    }

    /// `Rouge::Formatters::HTMLLineHighlighter`: every line ends with a line feed, and
    /// marked lines (counted from 1) are wrapped in `<span class="hll">`.
    static func markedLines(_ tokens: [Token], marked: Set<Int>) -> String {
        var html = ""
        for (index, line) in lines(tokens).enumerated() {
            let text = Self.html(line) + "\n"
            html += marked.contains(index + 1) ? "<span class=\"hll\">" + text + "</span>" : text
        }
        return html
    }

    /// `Rouge::Formatters::HTMLTable` with Jekyll's classes around already formatted code.
    static func table(code: String, formatted: String) -> String {
        var formatted = formatted
        var lineCount = code.utf8.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
        if !code.hasSuffix("\n") {
            lineCount += 1
            formatted += "\n"
        }
        let numbers = (1...lineCount).map(String.init).joined(separator: "\n") + "\n"
        return "<table class=\"rouge-table\"><tbody><tr><td class=\"gutter gl\"><pre class=\"lineno\">" + numbers
            + "</pre></td><td class=\"code\"><pre>" + formatted + "</pre></td></tr></tbody></table>"
    }

    /// Rouge's `escape_special_html_chars`: `&`, `<` and `>`.
    static func escape(_ text: String) -> String {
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
}
#endif
