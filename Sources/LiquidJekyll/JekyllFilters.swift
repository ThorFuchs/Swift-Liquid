// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import Liquid

/// Jekyll 4.4.1's `Jekyll::Filters` (MIT, Copyright (c) 2008-present Tom Preston-Werner
/// and Jekyll contributors) over Swift-Liquid values. Each filter follows the Ruby
/// method of the same name; comments name the deliberate differences.
enum JekyllFilters {
    /// The standard filters that Jekyll redefines.
    static let replacedStandardFilters: Set<String> = ["where", "sort", "find"]

    static var all: [LiquidFilter] {
        [
            markdownify, jsonify, xmlEscape, cgiEscape, uriEscape, slugify, normalizeWhitespace, numberOfWords,
            arrayToSentenceString, whereFilter, whereExp, find, findExp, groupBy, groupByExp, sort,
            push, pop, shift, unshift, inspect, toInteger,
            dateFilter("date_to_string", month: "%b"), dateFilter("date_to_long_string", month: "%B"),
            dateToXMLSchema, dateToRFC822, relativeURL, absoluteURL,
        ]
    }

    // MARK: Text

    static let markdown = JekyllMarkdown()

    /// `markdownify` with GitHub Pages' `CommonMarkGhPages` converter (ADR-0002, decision 5).
    static let markdownify = LiquidFilter("markdownify") { input, positional, named in
        try LiquidFilterArguments(positional, named: named).rejectExtraPositional(beyond: 0)
        return .string(try markdown.html(RubyValues.toS(input)))
    }

    static let jsonify = LiquidFilter.json(named: "jsonify")

    /// `xml_escape`: `&`, `<`, `>`, `"` and `'` as XML entities (Jekyll 4.4.1 output).
    static let xmlEscape = LiquidFilter("xml_escape") { input, _, _ in
        var result = ""
        for scalar in RubyValues.toS(input).unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return .string(result)
    }

    /// `CGI.escape`: unreserved bytes stay, a space becomes `+`, everything else `%XX`.
    static let cgiEscape = LiquidFilter("cgi_escape") { input, _, _ in
        .string(percentEncode(RubyValues.toS(input), keeping: unreserved, spaceAsPlus: true))
    }

    /// `Addressable::URI.normalize_component`: escapes are decoded, then every byte
    /// outside the reserved and unreserved sets is written as `%XX`.
    static let uriEscape = LiquidFilter("uri_escape") { input, _, _ in
        .string(percentEncode(percentDecode(RubyValues.toS(input)), keeping: unreserved.union(reserved), spaceAsPlus: false))
    }

    /// `Jekyll::Utils.slugify` with all modes; `latin` uses the i18n gem's default
    /// approximations, so it matches a site without custom transliteration rules.
    static let slugify = LiquidFilter("slugify") { input, positional, named in
        let arguments = LiquidFilterArguments(positional, named: named)
        guard positional.count <= 1 else {
            throw LiquidCallbackFailure("wrong number of arguments (given \(positional.count + 1), expected 1..2)")
        }
        let mode: String
        switch arguments.value(0) {
        case nil, .null?: mode = "default"
        case let value?: mode = RubyValues.toS(value)
        }
        switch input {
        case .null: return .null
        case .string(let string): return .string(slug(string, mode: mode))
        default: throw LiquidCallbackFailure("undefined method `gsub' for an instance of \(RubyValues.className(input))")
        }
    }

    static func slug(_ string: String, mode: String) -> String {
        guard ["raw", "default", "pretty", "ascii", "latin"].contains(mode) else { return string.lowercased() }
        let source = mode == "latin" ? LatinTransliteration.transliterate(string) : string
        let keeps: (Unicode.Scalar) -> Bool
        switch mode {
        case "raw": keeps = { !isRubySpace($0) }
        case "pretty": keeps = { isLetterMarkOrDigit($0) || "._~!$&'()+,;=@".unicodeScalars.contains($0) }
        case "ascii": keeps = { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }
        default: keeps = isLetterMarkOrDigit
        }
        var slug = ""
        var inRun = false
        for scalar in source.unicodeScalars {
            if keeps(scalar) {
                slug.unicodeScalars.append(scalar)
                inRun = false
            } else if !inRun {
                slug += "-"
                inRun = true
            }
        }
        return removeLineEdgeHyphens(slug).lowercased()
    }

    /// `slug.gsub!(/^-|-$/, "")`, where `^` and `$` match at every line.
    static func removeLineEdgeHyphens(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if scalar == "-" {
                let atLineStart = index == 0 || scalars[index - 1] == "\n"
                let atLineEnd = index == scalars.count - 1 || scalars[index + 1] == "\n"
                if atLineStart || atLineEnd { continue }
            }
            result.append(scalar)
        }
        return String(result)
    }

    static func isLetterMarkOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber: true
        default: false
        }
    }

    /// Ruby's `\s`: space, tab, line feed, vertical tab, form feed and carriage return.
    static func isRubySpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || ("\t"..."\r").contains(scalar)
    }

    static let normalizeWhitespace = LiquidFilter("normalize_whitespace") { input, _, _ in
        let words = RubyValues.toS(input).unicodeScalars.split(whereSeparator: isRubySpace)
        return .string(words.map { String(String.UnicodeScalarView($0)) }.joined(separator: " "))
    }

    /// `number_of_words` with the `cjk` and `auto` modes of Jekyll 4.1.
    static let numberOfWords = LiquidFilter("number_of_words") { input, positional, named in
        let arguments = LiquidFilterArguments(positional, named: named)
        let text = RubyValues.toS(input)
        let mode = arguments.value(0).map(RubyValues.toS)
        let cjk = text.unicodeScalars.filter(isCJK).count
        let words = text.unicodeScalars.split { isCJK($0) || isRubySpace($0) }.count
        let plain = text.unicodeScalars.split(whereSeparator: isRubySpace).count
        switch mode {
        case "cjk": return .integer(Int64(cjk + words))
        case "auto": return .integer(Int64(cjk == 0 ? plain : cjk + words))
        default: return .integer(Int64(plain))
        }
    }

    /// `\p{Han}\p{Katakana}\p{Hiragana}\p{Hangul}` by the Unicode 15.1 script ranges.
    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        let ranges: [ClosedRange<UInt32>] = [
            // Han
            0x2E80...0x2E99, 0x2E9B...0x2EF3, 0x2F00...0x2FD5, 0x3005...0x3005, 0x3007...0x3007, 0x3021...0x3029,
            0x3038...0x303B, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFA6D, 0xFA70...0xFAD9,
            0x16FE2...0x16FE3, 0x16FF0...0x16FF1, 0x20000...0x2A6DF, 0x2A700...0x2EBE0, 0x2F800...0x2FA1D,
            0x30000...0x323AF,
            // Hiragana
            0x3041...0x3096, 0x309D...0x309F, 0x1B001...0x1B11F, 0x1B132...0x1B132, 0x1B150...0x1B152, 0x1F200...0x1F200,
            // Katakana
            0x30A1...0x30FA, 0x30FD...0x30FF, 0x31F0...0x31FF, 0x32D0...0x32FE, 0x3300...0x3357, 0xFF66...0xFF6F,
            0xFF71...0xFF9D, 0x1AFF0...0x1AFFE, 0x1B000...0x1B000, 0x1B120...0x1B122, 0x1B155...0x1B155,
            0x1B164...0x1B167,
            // Hangul
            0x1100...0x11FF, 0x302E...0x302F, 0x3131...0x318E, 0x3200...0x321E, 0x3260...0x327E, 0xA960...0xA97C,
            0xAC00...0xD7A3, 0xD7B0...0xD7C6, 0xD7CB...0xD7FB, 0xFFA0...0xFFBE, 0xFFC2...0xFFC7, 0xFFCA...0xFFCF,
            0xFFD2...0xFFD7, 0xFFDA...0xFFDC,
        ]
        return ranges.contains { $0.contains(scalar.value) }
    }

    static let arrayToSentenceString = LiquidFilter("array_to_sentence_string") { input, positional, named in
        let connector = LiquidFilterArguments(positional, named: named).value(0).map(RubyValues.toS) ?? "and"
        let items = (input.arrayValue ?? []).map(RubyValues.toS)
        switch items.count {
        case 0: return .string("")
        case 1: return .string(items[0])
        case 2: return .string("\(items[0]) \(connector) \(items[1])")
        default: return .string(items.dropLast().joined(separator: ", ") + ", \(connector) \(items[items.count - 1])")
        }
    }

    // MARK: Collections

    /// The items of an array, or the values of a hash (`input.values if input.is_a?(Hash)`).
    static func collection(_ input: LiquidValue) -> [LiquidValue]? {
        switch input {
        case .array(let values): values
        case .object(let object): object.entries.map(\.value)
        default: nil
        }
    }

    /// `item_property`: a dotted path read from hashes, with integer steps into arrays.
    static func property(_ item: LiquidValue, _ path: String) -> LiquidValue {
        var value = item
        for step in path.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
            switch value {
            case .object(let object): value = object[step] ?? .null
            case .array(let values):
                guard let index = Int(step), values.indices.contains(index) else { return .null }
                value = values[index]
            default: return .null
            }
        }
        return value
    }

    /// `compare_property_vs_target`.
    static func matches(_ property: LiquidValue, _ target: LiquidValue) -> Bool {
        if target == .null { return property == .null }
        let wanted = RubyValues.toS(target)
        switch property {
        case .string(let string): return string == wanted
        case .array(let values): return values.contains { RubyValues.toS($0) == wanted }
        case .null: return false
        default: return RubyValues.toS(property) == wanted
        }
    }

    static func ignoresTarget(_ value: LiquidValue?) -> Bool {
        switch value {
        case .array?, .object?: true
        default: false
        }
    }

    static let whereFilter = LiquidFilter("where") { input, positional, named in
        let arguments = LiquidFilterArguments(positional, named: named)
        guard let name = arguments.value(0), name != .null, !ignoresTarget(arguments.value(1)) else { return input }
        guard let items = collection(input) else { return input }
        let target = arguments.value(1) ?? .null
        return .array(items.filter { matches(property($0, RubyValues.toS(name)), target) })
    }

    static let find = LiquidFilter("find") { input, positional, named in
        let arguments = LiquidFilterArguments(positional, named: named)
        guard let name = arguments.value(0), name != .null, !ignoresTarget(arguments.value(1)) else { return input }
        guard let items = collection(input) else { return input }
        let target = arguments.value(1) ?? .null
        return items.first { matches(property($0, RubyValues.toS(name)), target) } ?? .null
    }

    /// The items for which `expression` is truthy with the item bound to `variable`.
    static func selecting(_ items: [LiquidValue], _ arguments: LiquidFilterArguments, _ context: LiquidFilterContext,
                          first: Bool) async throws -> [LiquidValue] {
        let variable = try arguments.string(0)
        let condition = try context.prepareCondition(try arguments.string(1))
        var selected: [LiquidValue] = []
        for item in items where try await context.evaluate(condition, binding: [variable: item]) == .bool(true) {
            selected.append(item)
            if first { break }
        }
        return selected
    }

    static let whereExp = LiquidFilter(contextual: "where_exp") { input, arguments, context in
        guard let items = collection(input) else { return input }
        return .array(try await selecting(items, arguments, context, first: false))
    }

    static let findExp = LiquidFilter(contextual: "find_exp") { input, arguments, context in
        guard let items = collection(input) else { return input }
        return try await selecting(items, arguments, context, first: true).first ?? .null
    }

    /// Ruby's `group_by` keeps the first-seen order of keys.
    static func grouped(_ keyed: [(LiquidValue, LiquidValue)]) -> LiquidValue {
        var keys: [LiquidValue] = []
        var groups: [[LiquidValue]] = []
        for (key, item) in keyed {
            if let index = keys.firstIndex(of: key) { groups[index].append(item) } else { keys.append(key); groups.append([item]) }
        }
        return .array(zip(keys, groups).map {
            .object(["name": $0, "items": .array($1), "size": .integer(Int64($1.count))])
        })
    }

    /// The items `group_by` iterates: an array's items, or a hash's `[key, value]` pairs.
    static func groupable(_ input: LiquidValue) -> [LiquidValue]? {
        switch input {
        case .array(let values): values
        case .object(let object): object.entries.map { .array([.string($0.key), $0.value]) }
        default: nil
        }
    }

    static let groupBy = LiquidFilter("group_by") { input, positional, named in
        guard let items = groupable(input) else { return input }
        let name = RubyValues.toS(LiquidFilterArguments(positional, named: named).value(0) ?? .null)
        return grouped(items.map { (.string(RubyValues.toS(property($0, name))), $0) })
    }

    /// `group_by_exp`: the key is the expression's rendered value. Jekyll renders it to
    /// a string with Liquid 4; this keeps the value, so `30` groups as the number 30
    /// and `jsonify` writes it as Jekyll does.
    static let groupByExp = LiquidFilter(contextual: "group_by_exp") { input, arguments, context in
        guard let items = groupable(input) else { return input }
        let variable = try arguments.string(0)
        let expression = try context.prepareExpression(try arguments.string(1))
        var keyed: [(LiquidValue, LiquidValue)] = []
        for item in items {
            keyed.append((try await context.evaluate(expression, binding: [variable: item]), item))
        }
        return grouped(keyed)
    }

    static let sort = LiquidFilter("sort") { input, positional, named in
        let arguments = LiquidFilterArguments(positional, named: named)
        guard input != .null else { throw LiquidCallbackFailure("Cannot sort a null object.") }
        guard let items = groupable(input) else {
            throw LiquidCallbackFailure("undefined method `sort' for an instance of \(RubyValues.className(input))")
        }
        guard let name = arguments.value(0), name != .null else {
            return .array(try sortedPlain(items))
        }
        let nils = arguments.value(1).map(RubyValues.toS) ?? "first"
        let order: Int
        switch nils {
        case "first": order = -1
        case "last": order = 1
        default:
            throw LiquidCallbackFailure("Invalid nils order: '\(nils)' is not a valid nils order. It must be 'first' or 'last'.")
        }
        let path = RubyValues.toS(name)
        let keyed = items.map { (property($0, path), $0) }
        return .array(keyed.sorted { a, b in
            switch (a.0 == .null, b.0 == .null) {
            case (false, true): return -order < 0
            case (true, false): return order < 0
            default:
                let result = RubyValues.compare(a.0, b.0) ?? RubyValues.compare(RubyValues.toS(a.0), RubyValues.toS(b.0))
                return result < 0
            }
        }.map(\.1))
    }

    /// `Array#sort`: fails like Ruby when two items cannot be compared.
    static func sortedPlain(_ items: [LiquidValue]) throws -> [LiquidValue] {
        var failure: LiquidCallbackFailure?
        let sorted = items.sorted { a, b in
            guard failure == nil else { return false }
            guard let order = RubyValues.compare(a, b) else {
                failure = LiquidCallbackFailure("comparison of \(RubyValues.className(a)) with \(RubyValues.inspect(b)) failed")
                return false
            }
            return order < 0
        }
        if let failure { throw failure }
        return sorted
    }

    static let push = LiquidFilter("push") { input, positional, named in
        guard case .array(var values) = input else { return input }
        values.append(LiquidFilterArguments(positional, named: named).value(0) ?? .null)
        return .array(values)
    }

    static let unshift = LiquidFilter("unshift") { input, positional, named in
        guard case .array(var values) = input else { return input }
        values.insert(LiquidFilterArguments(positional, named: named).value(0) ?? .null, at: 0)
        return .array(values)
    }

    static func count(_ value: LiquidValue?) -> Int {
        max(0, Int(clamping: value.map(rubyInteger) ?? 1))
    }

    static let pop = LiquidFilter("pop") { input, positional, named in
        guard case .array(let values) = input else { return input }
        return .array(Array(values.dropLast(count(LiquidFilterArguments(positional, named: named).value(0)))))
    }

    static let shift = LiquidFilter("shift") { input, positional, named in
        guard case .array(let values) = input else { return input }
        return .array(Array(values.dropFirst(count(LiquidFilterArguments(positional, named: named).value(0)))))
    }

    /// `xml_escape(input.inspect)`.
    static let inspect = LiquidFilter("inspect") { input, _, _ in
        var result = ""
        for scalar in RubyValues.inspect(input).unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return .string(result)
    }

    static let toInteger = LiquidFilter("to_integer") { input, _, _ in
        switch input {
        case .bool(let flag): return .integer(flag ? 1 : 0)
        case .array, .object:
            throw LiquidCallbackFailure("undefined method `to_i' for an instance of \(RubyValues.className(input))")
        default: return .integer(rubyInteger(input))
        }
    }

    /// Ruby's `to_i`: a float truncates; a string reads an optional sign and digits
    /// (with single underscores between them) after leading whitespace.
    static func rubyInteger(_ value: LiquidValue) -> Int64 {
        switch value {
        case .integer(let integer): return integer
        case .number(let number):
            guard number.isFinite else { return 0 }
            return Int64(exactly: number.rounded(.towardZero)) ?? (number < 0 ? .min : .max)
        case .string(let string):
            var scalars = Substring(string).unicodeScalars.drop { isRubySpace($0) }
            var negative = false
            if let sign = scalars.first, sign == "-" || sign == "+" {
                negative = sign == "-"
                scalars = scalars.dropFirst()
            }
            var result: Int64 = 0
            var previousUnderscore = false
            var sawDigit = false
            for scalar in scalars {
                if ("0"..."9").contains(scalar) {
                    let digit = Int64(scalar.value - 48)
                    let (product, overflow1) = result.multipliedReportingOverflow(by: 10)
                    let (sum, overflow2) = product.addingReportingOverflow(digit)
                    result = overflow1 || overflow2 ? .max : sum
                    sawDigit = true
                    previousUnderscore = false
                } else if scalar == "_", sawDigit, !previousUnderscore {
                    previousUnderscore = true
                } else {
                    break
                }
            }
            return negative ? -result : result
        default: return 0
        }
    }

    // MARK: Dates

    /// Reads a date with the core `date` filter's Ruby-compatible parser and returns the
    /// Unix time, or nil for an empty value. Jekyll formats in the site's local time;
    /// the profile always uses UTC.
    static func time(_ input: LiquidValue, _ context: LiquidFilterContext) async throws -> Date? {
        if RubyValues.toS(input).isEmpty { return nil }
        let expression = try context.prepareExpression("jekyll_date_input | date: \"%s\"")
        let seconds = try await context.evaluate(expression, binding: ["jekyll_date_input": input])
        if case .string(let text) = seconds, let value = Int64(text) { return Date(timeIntervalSince1970: TimeInterval(value)) }
        if case .integer(let value) = seconds { return Date(timeIntervalSince1970: TimeInterval(value)) }
        throw LiquidCallbackFailure("Invalid Date: '\(RubyValues.inspect(input))' is not a valid datetime.")
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                         "October", "November", "December"]
    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    struct Parts {
        let year, month, day, hour, minute, second, weekday: Int
        init(_ date: Date) {
            let c = JekyllFilters.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            year = c.year!; month = c.month!; day = c.day!; hour = c.hour!; minute = c.minute!; second = c.second!
            weekday = c.weekday! - 1
        }
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        var monthName: String { JekyllFilters.months[month - 1] }
        var shortMonth: String { String(monthName.prefix(3)) }
        var clock: String { "\(two(hour)):\(two(minute)):\(two(second))" }
    }

    static func ordinal(_ day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    static func dateFilter(_ name: String, month: String) -> LiquidFilter {
        LiquidFilter(contextual: name) { input, arguments, context in
            guard let date = try await time(input, context) else { return input }
            let parts = Parts(date)
            let monthText = month == "%b" ? parts.shortMonth : parts.monthName
            if arguments.value(0).map(RubyValues.toS) == "ordinal" {
                let day = "\(parts.day)\(ordinal(parts.day))"
                if arguments.value(1).map(RubyValues.toS) == "US" { return .string("\(monthText) \(day), \(parts.year)") }
                return .string("\(day) \(monthText) \(parts.year)")
            }
            return .string("\(parts.two(parts.day)) \(monthText) \(parts.year)")
        }
    }

    static func year(_ year: Int) -> String {
        year >= 0 && year < 1000 ? String(repeating: "0", count: 4 - String(year).count) + String(year) : String(year)
    }

    static let dateToXMLSchema = LiquidFilter(contextual: "date_to_xmlschema") { input, _, context in
        guard let date = try await time(input, context) else { return input }
        let p = Parts(date)
        return .string("\(year(p.year))-\(p.two(p.month))-\(p.two(p.day))T\(p.clock)+00:00")
    }

    static let dateToRFC822 = LiquidFilter(contextual: "date_to_rfc822") { input, _, context in
        guard let date = try await time(input, context) else { return input }
        let p = Parts(date)
        return .string("\(weekdays[p.weekday]), \(p.two(p.day)) \(p.shortMonth) \(year(p.year)) \(p.clock) +0000")
    }

    // MARK: URLs

    static func siteSetting(_ key: String, _ context: LiquidFilterContext) async throws -> String {
        RubyValues.toS(try await context.value(at: ["site", key]))
    }

    static func ensureLeadingSlash(_ text: String) -> String {
        text.isEmpty || text.hasPrefix("/") ? text : "/" + text
    }

    /// The input as Jekyll's URL filters read it: a document's `url`, or the value's text.
    static func urlInput(_ input: LiquidValue) -> String {
        if case .object(let object) = input, let url = object["url"] { return RubyValues.toS(url) }
        return RubyValues.toS(input)
    }

    static func relative(_ input: String, baseurl: String) -> String {
        if URLNormalizer.isAbsolute(input) { return input }
        var base = baseurl
        if base.hasSuffix("/") { base.removeLast() }
        return URLNormalizer.normalize(ensureLeadingSlash(base) + ensureLeadingSlash(input))
    }

    static let relativeURL = LiquidFilter(contextual: "relative_url") { input, _, context in
        guard input != .null else { return .null }
        return .string(relative(urlInput(input), baseurl: try await siteSetting("baseurl", context)))
    }

    static let absoluteURL = LiquidFilter(contextual: "absolute_url") { input, _, context in
        guard input != .null else { return .null }
        let text = urlInput(input)
        if URLNormalizer.isAbsolute(text) { return .string(text) }
        let path = relative(text, baseurl: try await siteSetting("baseurl", context))
        let site = try await siteSetting("url", context)
        if site.isEmpty { return .string(path) }
        return .string(URLNormalizer.normalize(site + path))
    }

    // MARK: Percent encoding

    static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
    static let reserved = Set(":/?#[]@!$&'()*+,;=".utf8)

    static func percentEncode(_ text: String, keeping allowed: Set<UInt8>, spaceAsPlus: Bool) -> String {
        percentEncode(Array(text.utf8), keeping: allowed, spaceAsPlus: spaceAsPlus)
    }

    static func percentEncode(_ bytes: [UInt8], keeping allowed: Set<UInt8>, spaceAsPlus: Bool) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        for byte in bytes {
            if allowed.contains(byte) {
                result.append(byte)
            } else if byte == 32, spaceAsPlus {
                result.append(43)
            } else {
                result += [37, hex[Int(byte >> 4)], hex[Int(byte & 15)]]
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    static func percentDecode(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        var result: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == 37, index + 2 < bytes.count, let high = hexValue(bytes[index + 1]),
               let low = hexValue(bytes[index + 2]) {
                result.append(high << 4 | low)
                index += 3
            } else {
                result.append(bytes[index])
                index += 1
            }
        }
        return result
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: nil
        }
    }
}
#endif
