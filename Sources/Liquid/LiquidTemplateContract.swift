// SPDX-License-Identifier: Apache-2.0

/// The input contract a template declares in its first `{% doc %}` block.
///
/// The syntax follows Shopify LiquidDoc: free text or `@description` for the
/// summary, `@param {type} name - description` for inputs, `[name]` for optional
/// inputs and `@example` for usage. Swift Liquid adds `[name=literal]` for a
/// default value, `@slot name - description` for the slots a layout offers and
/// `@part name - description` for the parts (`parts` profile) a template produces.
/// Other annotations are kept as written in ``annotations``.
///
/// Reading a contract is syntactic and on demand: it never renders, and parsing
/// or rendering a template does not read it.
public struct LiquidTemplateContract: Sendable, Equatable {
    /// One declared input.
    public struct Parameter: Sendable, Equatable {
        /// The input name.
        public let name: String
        /// The declared type; nil when the declaration has no type.
        public let type: LiquidContractType?
        /// False for `[name]` and for a parameter with a default value.
        public let isRequired: Bool
        /// The default from `[name=literal]`; nil when none is declared.
        public let defaultValue: LiquidValue?
        /// The text after ` - `, including continuation lines; nil when empty.
        public let summary: String?
        /// The `@param` line in the template source.
        public let range: LiquidSourceRange?
    }

    /// A named slot a caller may fill, declared with `@slot name - description`.
    public struct Slot: Sendable, Equatable {
        /// The slot name; `default` names the anonymous block.
        public let name: String
        /// The text after ` - `; nil when empty.
        public let summary: String?
        /// The `@slot` line in the template source.
        public let range: LiquidSourceRange?
    }

    /// A named part the template produces, declared with `@part name - description`.
    public struct Part: Sendable, Equatable {
        /// The part name, as in `{% part 'name' %}`.
        public let name: String
        /// The text after ` - `; nil when empty.
        public let summary: String?
        /// The `@part` line in the template source.
        public let range: LiquidSourceRange?
    }

    /// An annotation this version does not interpret, such as `@deprecated`.
    public struct Annotation: Sendable, Equatable {
        /// The annotation name without `@`.
        public let name: String
        /// The text after the name, including continuation lines, trimmed.
        public let text: String
        /// The annotation line in the template source.
        public let range: LiquidSourceRange?
    }

    /// The free text before the first annotation, or the first `@description`.
    public let summary: String?
    /// Declared inputs in source order.
    public let parameters: [Parameter]
    /// Declared slots in source order.
    public let slots: [Slot]
    /// Declared parts in source order.
    public let parts: [Part]
    /// The text of each `@example`, with common indentation removed.
    public let examples: [String]
    /// Annotations this version does not interpret, in source order.
    public let annotations: [Annotation]
    /// The whole `{% doc %}…{% enddoc %}` block.
    public let range: LiquidSourceRange?

    /// Problems found while reading the block; reported by ``LiquidEngine/checkContract(_:in:)``.
    internal let problems: [LiquidContractFinding]

    /// The parameter with this exact name, if declared.
    /// - Parameter name: The parameter name.
    /// - Returns: The first parameter declared with that name.
    public func parameter(named name: String) -> Parameter? {
        parameters.first { $0.name.utf8.elementsEqual(name.utf8) }
    }
}

/// A declared parameter type.
@nonexhaustive public indirect enum LiquidContractType: Sendable, Hashable, CustomStringConvertible {
    /// `string`.
    case string
    /// `number`: an integer or a decimal.
    case number
    /// `boolean`.
    case boolean
    /// `object`: any object, fields unchecked.
    case object
    /// `T[]`: an array whose elements are `T`.
    case array(LiquidContractType)
    /// Any other name, such as `post`; the host maps it to a JSON Schema.
    case named(String)

    /// The type as written in a declaration, such as `post[]`.
    public var description: String {
        switch self {
        case .string: "string"
        case .number: "number"
        case .boolean: "boolean"
        case .object: "object"
        case .array(let element): "\(element)[]"
        case .named(let name): name
        }
    }
}

extension LiquidEngine {
    /// Reads the input contract from the template's first `{% doc %}` block.
    /// - Parameter template: A parsed template.
    /// - Returns: The contract, or nil when the template has no `doc` block.
    public func inspectContract(_ template: LiquidTemplate) throws -> LiquidTemplateContract? {
        try limits.validate()
        guard template.source.utf8.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        return ContractReader.read(template.source, sourceID: .root)
    }

    /// Parses a source with the given mode and reads its input contract.
    /// - Parameters:
    ///   - template: Template source.
    ///   - syntaxMode: Parser mode; `.lax` by default.
    /// - Returns: The contract, or nil when the template has no `doc` block.
    public func inspectContract(template: String, syntaxMode: LiquidSyntaxMode = .lax) throws -> LiquidTemplateContract? {
        try inspectContract(LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits))
    }
}

// MARK: - Reading

internal enum ContractReader {
    /// Finds the doc blocks of a source: byte ranges of the whole block and of its body.
    static func docBlocks(_ bytes: [UInt8]) -> [(block: Range<Int>, body: Range<Int>)] {
        var result: [(Range<Int>, Range<Int>)] = []
        var index = 0
        func find(_ needle: [UInt8], from start: Int) -> Int? {
            var at = start
            while at + needle.count <= bytes.count {
                if bytes[at] == needle[0] && (needle.count == 1 || bytes[at + 1] == needle[1]) { return at }
                at += 1
            }
            return nil
        }
        func tagName(open: Int, close: Int) -> String {
            var cursor = open + 2
            if cursor < close, bytes[cursor] == 45 { cursor += 1 }
            while cursor < close, isSpace(bytes[cursor]) { cursor += 1 }
            var end = cursor
            while end < close, isIdentifier(bytes[end]) { end += 1 }
            return String(decoding: bytes[cursor..<end], as: UTF8.self)
        }
        /// The `{%` of the closing tag and the end of its `%}`.
        func closing(_ name: String, from start: Int) -> (Int, Int)? {
            var at = start
            while let open = find([123, 37], from: at) {
                guard let close = find([37, 125], from: open + 2) else { return nil }
                if tagName(open: open, close: close) == "end" + name { return (open, close + 2) }
                at = close + 2
            }
            return nil
        }
        while index + 1 < bytes.count {
            guard bytes[index] == 123, bytes[index + 1] == 123 || bytes[index + 1] == 37 else { index += 1; continue }
            if bytes[index + 1] == 123 {
                guard let close = find([125, 125], from: index + 2) else { break }
                index = close + 2
                continue
            }
            guard let close = find([37, 125], from: index + 2) else { break }
            let name = tagName(open: index, close: close)
            let open = index
            index = close + 2
            switch name {
            case "raw", "comment":
                guard let end = closing(name, from: index) else { return result }
                index = end.1
            case "doc":
                guard let end = closing("doc", from: index) else { return result }
                result.append((open..<end.1, index..<end.0))
                index = end.1
            default:
                break
            }
        }
        return result
    }

    private struct Line {
        let text: Substring
        let start: Int
    }

    private struct Entry {
        let name: String
        var lines: [Substring]
        let range: Range<Int>
    }

    static func read(_ source: String, sourceID: LiquidSourceID) -> LiquidTemplateContract? {
        let bytes = Array(source.utf8)
        let blocks = docBlocks(bytes)
        guard let first = blocks.first else { return nil }
        func range(_ bytes: Range<Int>) -> LiquidSourceRange { LiquidSourceRange(template: sourceID, utf8: bytes) }
        var problems: [LiquidContractFinding] = []
        for extra in blocks.dropFirst() {
            problems.append(.init(rule: .duplicateDoc, severity: .warning,
                                  message: "Only the first doc block declares the contract; this one is ignored.",
                                  range: range(extra.block)))
        }

        // Split the body into lines with their byte offsets.
        var lines: [Line] = []
        var lineStart = first.body.lowerBound
        var cursor = lineStart
        while cursor <= first.body.upperBound {
            if cursor == first.body.upperBound || bytes[cursor] == 10 {
                var end = cursor
                if end > lineStart, bytes[end - 1] == 13 { end -= 1 }
                lines.append(Line(text: Substring(decoding: bytes[lineStart..<end], as: UTF8.self), start: lineStart))
                lineStart = cursor + 1
            }
            cursor += 1
        }

        // Group lines into the leading text and annotation entries.
        var leading: [Substring] = []
        var entries: [Entry] = []
        for line in lines {
            let trimmed = line.text.drop { $0 == " " || $0 == "\t" }
            if trimmed.first == "@", let nameEnd = trimmed.dropFirst().firstIndex(where: { !$0.isLetter && $0 != "_" && $0 != "-" })
                ?? Optional(trimmed.endIndex), nameEnd > trimmed.index(after: trimmed.startIndex) {
                let name = String(trimmed[trimmed.index(after: trimmed.startIndex)..<nameEnd])
                let offset = line.start + line.text.utf8.distance(from: line.text.startIndex, to: trimmed.startIndex)
                let endOffset = line.start + line.text.utf8.count
                entries.append(Entry(name: name, lines: [trimmed[nameEnd...]], range: offset..<endOffset))
            } else if entries.isEmpty {
                leading.append(line.text)
            } else {
                entries[entries.count - 1].lines.append(line.text)
            }
        }

        var summary = paragraph(leading)
        var parameters: [LiquidTemplateContract.Parameter] = []
        var slots: [LiquidTemplateContract.Slot] = []
        var parts: [LiquidTemplateContract.Part] = []
        var examples: [String] = []
        var annotations: [LiquidTemplateContract.Annotation] = []
        for entry in entries {
            let where_ = range(entry.range)
            switch entry.name {
            case "param":
                switch parseParameter(entry.lines, range: where_) {
                case .success(let parameter):
                    if parameters.contains(where: { $0.name == parameter.name }) {
                        problems.append(.init(rule: .duplicateParameter, severity: .error,
                                              message: "Parameter '\(parameter.name)' is declared more than once.", range: where_))
                    } else {
                        parameters.append(parameter)
                    }
                    problems += typeProblems(parameter)
                case .failure(let finding):
                    problems.append(finding)
                }
            case "slot", "part":
                let text = entry.lines[0].drop { $0 == " " || $0 == "\t" }
                let nameEnd = text.firstIndex { !isIdentifierCharacter($0) } ?? text.endIndex
                let name = String(text[..<nameEnd])
                let isSlot = entry.name == "slot"
                guard !name.isEmpty else {
                    let example = isSlot ? "'@slot header - Page header'" : "'@part hero - Opening section'"
                    problems.append(.init(rule: .malformedParameter, severity: .error,
                                          message: "@\(entry.name) needs a name, as in \(example).", range: where_))
                    continue
                }
                if isSlot ? slots.contains(where: { $0.name == name }) : parts.contains(where: { $0.name == name }) {
                    problems.append(.init(rule: .duplicateParameter, severity: .error,
                                          message: "\(isSlot ? "Slot" : "Part") '\(name)' is declared more than once.", range: where_))
                    continue
                }
                let summary = description(text[nameEnd...], continuation: entry.lines.dropFirst())
                if isSlot { slots.append(.init(name: name, summary: summary, range: where_)) }
                else { parts.append(.init(name: name, summary: summary, range: where_)) }
            case "example":
                examples.append(dedent(Array(entry.lines.dropFirst()), first: entry.lines[0]))
            case "description":
                if summary == nil { summary = paragraph(entry.lines) }
            default:
                annotations.append(.init(name: entry.name, text: paragraph(entry.lines) ?? "", range: where_))
            }
        }
        return LiquidTemplateContract(summary: summary, parameters: parameters, slots: slots, parts: parts, examples: examples,
                                      annotations: annotations, range: range(first.block), problems: problems)
    }

    // MARK: Parameters

    private enum ParameterParse {
        case success(LiquidTemplateContract.Parameter)
        case failure(LiquidContractFinding)
    }

    private static func parseParameter(_ lines: [Substring], range: LiquidSourceRange)
        -> ParameterParse {
        func malformed(_ message: String) -> ParameterParse {
            .failure(.init(rule: .malformedParameter, severity: .error, message: message, range: range))
        }
        var text = lines[0].drop { $0 == " " || $0 == "\t" }
        var type: LiquidContractType?
        if text.first == "{" {
            guard let close = text.firstIndex(of: "}") else { return malformed("The type is missing its closing '}'.") }
            let spelled = text[text.index(after: text.startIndex)..<close].trimmingSpaces()
            guard let parsed = parseType(spelled) else {
                return malformed("'\(spelled)' is not a type; use string, number, boolean, object, a type name or T[].")
            }
            type = parsed
            text = text[text.index(after: close)...].drop { $0 == " " || $0 == "\t" }
        }
        var required = true
        var defaultValue: LiquidValue?
        let name: String
        if text.first == "[" {
            required = false
            var inner = text.dropFirst()
            let nameEnd = inner.firstIndex { !isIdentifierCharacter($0) } ?? inner.endIndex
            name = String(inner[..<nameEnd])
            inner = inner[nameEnd...].drop { $0 == " " }
            if inner.first == "=" {
                inner = inner.dropFirst().drop { $0 == " " }
                guard let (value, rest) = parseLiteral(inner) else {
                    return malformed("The default of '\(name)' must be a string, number, true, false or nil literal.")
                }
                defaultValue = value
                inner = rest.drop { $0 == " " }
            }
            guard inner.first == "]" else { return malformed("The optional parameter '\(name)' is missing its closing ']'.") }
            text = inner.dropFirst()
        } else {
            let nameEnd = text.firstIndex { !isIdentifierCharacter($0) } ?? text.endIndex
            name = String(text[..<nameEnd])
            text = text[nameEnd...]
        }
        guard let first = name.unicodeScalars.first, first == "_" || first.properties.isAlphabetic else {
            return malformed("@param needs a name, as in '@param {string} title - Page title'.")
        }
        let summary = description(text, continuation: lines.dropFirst())
        return .success(.init(name: name, type: type, isRequired: required, defaultValue: defaultValue,
                              summary: summary, range: range))
    }

    static func parseType(_ text: Substring) -> LiquidContractType? {
        var base = text
        var depth = 0
        while base.hasSuffix("[]") { base = base.dropLast(2).trimmingSpaces(); depth += 1 }
        guard let first = base.unicodeScalars.first, first == "_" || first.properties.isAlphabetic,
              base.allSatisfy(isIdentifierCharacter) else { return nil }
        var type: LiquidContractType
        switch base {
        case "string": type = .string
        case "number": type = .number
        case "boolean": type = .boolean
        case "object": type = .object
        default: type = .named(String(base))
        }
        for _ in 0..<depth { type = .array(type) }
        return type
    }

    private static func typeProblems(_ parameter: LiquidTemplateContract.Parameter) -> [LiquidContractFinding] {
        var problems: [LiquidContractFinding] = []
        if case .array(.array) = parameter.type {
            problems.append(.init(rule: .invalidType, severity: .error,
                                  message: "'\(parameter.type!)': arrays have one dimension.", range: parameter.range))
        }
        if let value = parameter.defaultValue, let type = parameter.type,
           ContractTyping.literal(value, matches: type) == false {
            problems.append(.init(rule: .invalidDefault, severity: .error,
                                  message: "The default of '\(parameter.name)' is not a \(type).", range: parameter.range))
        }
        return problems
    }

    /// A Liquid literal at the start of the text and the text after it.
    static func parseLiteral(_ text: Substring) -> (LiquidValue, Substring)? {
        guard let first = text.first else { return nil }
        if first == "\"" || first == "'" {
            let body = text.dropFirst()
            guard let close = body.firstIndex(of: first) else { return nil }
            return (.string(String(body[..<close])), body[body.index(after: close)...])
        }
        let end = text.firstIndex { $0 == "]" || $0 == " " || $0 == "\t" } ?? text.endIndex
        let word = text[..<end]
        let rest = text[end...]
        switch word {
        case "true": return (.bool(true), rest)
        case "false": return (.bool(false), rest)
        case "nil", "null": return (.null, rest)
        default: break
        }
        if let integer = Int64(word) { return (.integer(integer), rest) }
        if word.contains("."), word.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }),
           let number = Double(word), number.isFinite { return (.number(number), rest) }
        return nil
    }

    // MARK: Text

    private static func description(_ text: Substring, continuation: ArraySlice<Substring>) -> String? {
        var head = text.trimmingSpaces()
        if head.hasPrefix("-") { head = head.dropFirst().trimmingSpaces() }
        return paragraph([head] + continuation)
    }

    /// Joins lines, trimming each and dropping leading and trailing blank lines.
    private static func paragraph(_ lines: [Substring]) -> String? {
        var trimmed = lines.map { $0.trimmingSpaces() }
        while trimmed.first?.isEmpty == true { trimmed.removeFirst() }
        while trimmed.last?.isEmpty == true { trimmed.removeLast() }
        return trimmed.isEmpty ? nil : trimmed.joined(separator: "\n")
    }

    private static func dedent(_ lines: [Substring], first: Substring) -> String {
        var all = (first.trimmingSpaces().isEmpty ? [] : [first.trimmingSpaces()]) + lines
        while all.first?.trimmingSpaces().isEmpty == true { all.removeFirst() }
        while all.last?.trimmingSpaces().isEmpty == true { all.removeLast() }
        let indent = all.filter { !$0.trimmingSpaces().isEmpty }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        return all.map { line in
            let stripped = line.dropFirst(min(indent, line.prefix { $0 == " " || $0 == "\t" }.count))
            return String(stripped.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        }.joined(separator: "\n")
    }

    static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }
    static func isIdentifier(_ byte: UInt8) -> Bool {
        (byte >= 97 && byte <= 122) || (byte >= 65 && byte <= 90) || (byte >= 48 && byte <= 57) || byte == 95
    }
    static func isIdentifierCharacter(_ character: Character) -> Bool {
        character == "_" || character == "-" || character == "?" || character.isLetter || character.isNumber
    }
}

private extension Substring {
    func trimmingSpaces() -> Substring {
        let start = drop { $0 == " " || $0 == "\t" }
        var end = start.endIndex
        while end > start.startIndex, start[start.index(before: end)] == " " || start[start.index(before: end)] == "\t" {
            end = start.index(before: end)
        }
        return start[start.startIndex..<end]
    }
}
