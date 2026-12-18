// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+Filters.swift
//  LiquidRenderer
//
//

import Foundation

extension Renderer {
    // These pinned Shopify filters coerce their input with Liquid::Utils.to_s.
    private static let inspectingStringFilters: Set<String> = [
        "upcase", "downcase", "capitalize", "strip", "lstrip", "rstrip",
        "escape", "escape_once", "url_encode", "url_decode", "base64_encode",
        "base64_url_safe_encode", "truncate", "truncatewords", "split", "strip_html",
        "strip_newlines", "newline_to_br", "replace", "replace_first", "replace_last",
        "remove", "remove_first", "remove_last", "append", "prepend", "squish"
    ]

    private static let hostNodeNumericFilters: Set<String> = [
        "abs", "plus", "minus", "times", "divided_by", "modulo", "round", "ceil", "floor", "at_least", "at_most"
    ]

    private func filterArgumentPrimary(_ value: RuntimeValue, name: InlineString) -> RuntimeValue {
        if hostNodeContextEnabled, value.isHostNode, Self.hostNodeNumericFilters.contains(name.string) { return .integer(Int64(0)) }
        return systemPrimary(value)
    }

    // MARK: - Filter Application

    internal func applyFilter(_ filter: Filter, to value: RuntimeValue, isChained: Bool = false, chainPosition: Int = 0) async throws -> RuntimeValue {
        return try await applyFilterFast(filter, to: value)
    }

    @inline(__always)
    internal func applyFilterFast(_ filter: Filter, to input: RuntimeValue) async throws -> RuntimeValue {
        let value = try await applyFilterCore(filter, to: input)
        assertLiquidIntegerDomain(value, filter.name.string)
        if let number = value.doubleValue, !number.isFinite {
            if input.isNonFinite { return .nonFinite(RuntimeNonFinite(value: number)) }
            throw LiquidError.invalidValue("Arithmetic produced a non-finite number")
        }
        if let text = value.stringValue { try budget.output(text) }
        return value
    }

    internal func applyFilterCore(_ filter: Filter, to input: RuntimeValue) async throws -> RuntimeValue {
        try budget.step()
        guard standardFilterNames.contains(filter.name.string) else {
            if let custom = customFilters[ScalarKey(filter.name.string)] {
                return try await applyCustomFilter(custom, syntax: filter, input: input)
            }
            if configuration.strictMode { throw RenderError.undefinedFilter(filter.name.string) }
            return input
        }
        if filter.name.equals("h") { return try await applyFilterCore(Filter(name: "escape", arguments: filter.arguments, namedArguments: filter.namedArguments), to: input) }
        if hostOpaqueContextEnabled, input.isHostOpaque {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               filter.name.equals("first") || filter.name.equals("last") { return .null }
            let collectionFilters: Set<String> = ["reverse", "sort", "sort_natural", "concat", "compact", "uniq", "map", "where", "reject", "find", "find_index", "has"]
            if collectionFilters.contains(filter.name.string) {
                return try await applyFilterCore(filter, to: .array([input]))
            }
        }
        if hostNodeContextEnabled, input.isHostNode {
            if filter.name.equals("size"), filter.arguments.isEmpty, filter.namedArguments.isEmpty { return .integer(Int64(0)) }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                _ = try await evaluateFilterArgumentsFast(filter.arguments)
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try await evaluateExpression(allow)
                }
                return input
            }
            if Self.hostNodeNumericFilters.contains(filter.name.string) {
                return try await applyFilterCore(filter, to: .integer(0))
            }
        }
        if hostSequenceContextEnabled, let sequence = input.hostSequenceValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty {
                if filter.name.equals("size") { return .integer(sequence.values.count.liquidInteger) }
                if filter.name.equals("first") { return sequence.values.first ?? .null }
                if filter.name.equals("last") { return sequence.values.last ?? .null }
            }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                _ = try await evaluateFilterArgumentsFast(filter.arguments)
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try await evaluateExpression(allow)
                }
                return input
            }
            let arrayFilters: Set<String> = ["join", "reverse", "sort", "sort_natural", "uniq", "compact", "map", "where", "reject", "find", "find_index", "has", "sum", "concat"]
            if arrayFilters.contains(filter.name.string) {
                return try await applyFilterCore(filter, to: .array(sequence.values))
            }
        }
        if boxedStringContextEnabled, let boxed = input.hostStringValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty {
                if filter.name.equals("size") { return .integer(Int64(0)) }
                if filter.name.equals("first") || filter.name.equals("last") { return .null }
            }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                let fallback: RuntimeValue = filter.arguments.isEmpty ? "" : try await evaluateFilterArgumentFast(filter.arguments[0])
                var allowFalse = false
                if filter.arguments.count == 2 {
                    let options = try await evaluateFilterArgumentFast(filter.arguments[1])
                    if let option = dictValue(options, forKey: "allow_false") { allowFalse = isTruthy(option) }
                }
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    allowFalse = isTruthy(try await evaluateExpression(allow))
                }
                return boxed.value == nil && !allowFalse ? fallback : input
            }
            if let text = boxed.value, filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               filter.name.equals("base64_decode") || filter.name.equals("base64_url_safe_decode") {
                let urlSafe = filter.name.equals("base64_url_safe_decode")
                let normalized = urlSafe ? text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") : text
                let padding = urlSafe && !normalized.contains("=") ? (4 - normalized.utf8.count % 4) % 4 : 0
                let padded = normalized + String(repeating: "=", count: padding)
                guard let decoded = Data(base64Encoded: padded) else {
                    throw RenderError.custom("invalid base64 provided to \(filter.name.string)")
                }
                let canonical = decoded.base64EncodedString()
                let expected = urlSafe && !normalized.contains("=") ? canonical.trimmingCharacters(in: CharacterSet(charactersIn: "=")) : canonical
                guard normalized == expected else {
                    throw RenderError.custom("invalid base64 provided to \(filter.name.string)")
                }
                guard let result = String(data: decoded, encoding: .utf8) else {
                    throw LiquidError.invalidValue("Decoded boxed string is not valid UTF-8")
                }
                return .string(result)
            }
            if filter.namedArguments.isEmpty {
                let name = filter.name.string
                if ["reverse", "sort", "sort_natural", "concat"].contains(name) {
                    return try await applyFilterCore(filter, to: .array([input]))
                }
                if ["compact", "uniq", "map", "where", "reject", "find", "find_index", "has"].contains(name) {
                    let evaluated = try await evaluateFilterArgumentsFast(filter.arguments)
                    let args = evaluated.map { systemPrimary($0) }
                    try validateFilterArgs(filter.name, args: args)
                    switch name {
                    case "compact": return args.first == nil || args.first.isNull ? .array([input]) : RuntimeValue.array([])
                    case "uniq": return boxed.value == nil && args.first != nil && !(args.first.isNull) ? .null : .array([input])
                    case "map": return .array([(args.first.stringValue == "to_liquid" ? input : .null)])
                    case "where": return RuntimeValue.array([])
                    case "reject": return .array([input])
                    case "find", "find_index": return .null
                    case "has": return false
                    default: break
                    }
                }
            }
            if boxed.value == nil && (Self.inspectingStringFilters.contains(filter.name.string) ||
                ["split", "slice", "join", "date", "base64_decode", "base64_url_safe_decode"].contains(filter.name.string)) {
                throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
            }
        }
        if input.isHostNumber {
            if filter.name.equals("size"), filter.arguments.isEmpty, filter.namedArguments.isEmpty { return .integer(Int64(0)) }
            if filter.name.equals("default"), filter.arguments.count == 1 {
                _ = try await evaluateFilterArgumentFast(filter.arguments[0])
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try await evaluateExpression(allow)
                }
                return input
            }
        }
        if let boxed = input.hostBooleanValue, filter.name.equals("default"), filter.arguments.count == 1 {
            let fallback = try await evaluateFilterArgumentFast(filter.arguments[0])
            if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value,
               systemPrimary(try await evaluateExpression(allow)).boolValue == true { return input }
            return boxed.value ? input : fallback
        }
        if let wrapped = input.systemValue, filter.name.equals("default"), !filter.arguments.isEmpty {
            let fallback = try await evaluateFilterArgumentFast(filter.arguments[0])
            if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value,
               systemPrimary(try await evaluateExpression(allow)).boolValue == true {
                return wrapped.primary.isNull || (wrapped.primary.stringValue)?.isEmpty == true ? fallback : input
            }
            return isNilOrEmpty(wrapped.primary) ? fallback : input
        }
        let value: RuntimeValue
        let primary = systemPrimary(input)
        if let range = primary.rangeValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               let result = range.commandValue(for: filter.name.string) { return .integer(result) }
            let arrayFilters: Set<String> = ["join", "first", "last", "size", "sort", "sort_natural", "reverse", "map", "where", "reject", "find", "find_index", "has", "sum", "uniq", "compact", "concat"]
            value = arrayFilters.contains(filter.name.string) ? .array(range.values) : .string(range.description)
        } else if Self.inspectingStringFilters.contains(filter.name.string),
                  primary.isArray || isDictLike(primary) {
            value = try .string(rubyInspect(primary))
        } else { value = primary }

        // Handle default filter with allow_false named argument
        if filter.name.equals("default"), !filter.namedArguments.isEmpty {
            let defaultValue = filter.arguments.isEmpty ? "" : try await evaluateFilterArgumentFast(filter.arguments[0])
            if let allowFalseExpr = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                let allowFalse = systemPrimary(try await evaluateExpression(allowFalseExpr))
                if allowFalse.boolValue == true {
                    // Preserve false while still treating all empty containers
                    // as empty, as in Shopify's default filter.
                    if let boolean = value.boolValue, !boolean { return value }
                    return isNilOrEmpty(value) ? defaultValue : value
                }
            }
            return isNilOrEmpty(value) ? defaultValue : value
        }

        switch filter.arguments.count {
        case 0:
            if let builtinKind = filter.builtinKind,
               let result = try applyBuiltinFilterWithoutArguments(kind: builtinKind, to: value) {
                return result
            }
            return try await applyFilterInternal(filterName: filter.name, to: value, args: [])
        case 1:
            let argument: RuntimeValue
            if let literalArgument = filter.singleLiteralIntegerArgument {
                argument = .integer(Int64(literalArgument))
            } else {
                let evaluated = try await evaluateFilterArgumentFast(filter.arguments[0])
                argument = filter.name.equals("default") ? evaluated : filterArgumentPrimary(evaluated, name: filter.name)
            }
            if let builtinKind = filter.builtinKind,
               let result = try applyBuiltinFilterSingleArgument(kind: builtinKind, to: value, argument: argument) {
                return result
            }
            return try await applyFilterInternal(filterName: filter.name, to: value, args: [argument])
        default:
            let evaluated = try await evaluateFilterArgumentsFast(filter.arguments)
            let args = filter.name.equals("default") ? evaluated : evaluated.map { filterArgumentPrimary($0, name: filter.name) }
            return try await applyFilterInternal(filterName: filter.name, to: value, args: args)
        }
    }

    @inline(__always)
    internal func applyBuiltinFilterWithoutArguments(kind: Filter.BuiltinKind, to value: RuntimeValue) throws -> RuntimeValue? {
        switch kind {
        case .upcase:
            return .string(stringify(value).uppercased())
        case .downcase:
            return .string(stringify(value).lowercased())
        case .capitalize:
            return .string(String(String.UnicodeScalarView(stringify(value).unicodeScalars.prefix(1))).capitalized + String(String.UnicodeScalarView(stringify(value).unicodeScalars.dropFirst())).lowercased())
        case .size:
            return .integer(getSize(value))
        case .first:
            return getFirst(value)
        case .last:
            return getLast(value)
        case .strip:
            return .string(stringify(value).trimmingCharacters(in: .whitespacesAndNewlines))
        case .reverse:
            return reverseValue(value)
        case .raw:
            return .safeHTML(SafeHTML(stringify(value, escape: false)))
        case .escape:
            return .string(HTMLEscape.escape(stringify(value, escape: false)))
        case .escapeOnce:
            return .string(HTMLEscape.escapeOnce(stringify(value, escape: false)))
        case .lstrip:
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))
        case .rstrip:
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression))
        case .abs:
            if let intVal = value.int64Value {
                guard intVal != Int64.min else { throw LiquidError.invalidValue("Integer overflow") }
                return .integer(Swift.abs(intVal))
            }
            if let double = value.doubleValue { return .number(Swift.abs(double)) }
            let a = abs(numericValue(value) ?? 0)
            return a == a.rounded(.towardZero) ? .integer(try checkedInteger(a)) : .number(a)
        case .date:
            throw RenderError.undefinedFilter("date: missing required format argument")
        case .json:
            return try jsonEncode(value)
        case .sum:
            return try sumValues(value)
        case .uniq:
            return try uniqueArray(value)
        case .compact:
            return compactArray(value)
        case .slugify:
            return .string(slugify(stringify(value)))
        default:
            return nil
        }
    }

    @inline(__always)
    internal func applyBuiltinFilterSingleArgument(kind: Filter.BuiltinKind, to value: RuntimeValue, argument: RuntimeValue) throws -> RuntimeValue? {
        switch kind {
        case .join:
            return try .string(joinArray(value, separator: joinSeparator(argument)))
        case .split:
            return applySplitFilter(value, separator: argument)
        case .append:
            return .string(stringify(value) + stringify(argument))
        case .prepend:
            return .string(stringify(argument) + stringify(value))
        case .plus:
            return try add(value, argument)
        case .minus:
            return try subtract(value, argument)
        case .times:
            return try multiply(value, argument)
        case .dividedBy:
            return try divide(value, argument)
        case .round:
            return roundNumber(value, precision: integerValue(argument)?.clampedCount ?? 0)
        case .atLeast:
            if let l = value.int64Value, let r = argument.int64Value { return .integer(Swift.max(l, r)) }
            let left = numericValue(value) ?? 0, right = numericValue(argument) ?? 0
            let result = Swift.max(left, right)
            if result == result.rounded(.towardZero) { return try .integer(checkedInteger(result)) }
            return .number(result)
        case .atMost:
            if let l = value.int64Value, let r = argument.int64Value { return .integer(Swift.min(l, r)) }
            let left = numericValue(value) ?? 0, right = numericValue(argument) ?? 0
            let result = Swift.min(left, right)
            if result == result.rounded(.towardZero) { return try .integer(checkedInteger(result)) }
            return .number(result)
        case .date:
            return try formatDate(value, format: stringify(argument))
        case .map:
            return try mapFilter(value, args: [argument])
        case .sort:
            return try sortFilter(value, args: [argument])
        case .limit:
            guard let array = value.arrayValue else { return value }
            return .array(Array(array.prefix(integerValue(argument)?.clampedCount ?? 0)))
        case .offset:
            guard let array = value.arrayValue else { return value }
            return .array(Array(array.dropFirst(integerValue(argument)?.clampedCount ?? 0)))
        case .default:
            return isNilOrEmpty(value) ? argument : value
        default:
            return nil
        }
    }

    @inline(__always)
    internal func evaluateFilterArgumentFast(_ expression: LiquidExpression) async throws -> RuntimeValue {
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)
        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            return try await evaluateExpressionFast(expression)
        default:
            return try await evaluateExpressionFast(expression)
        }
    }

    @inline(__always)
    internal func evaluateFilterArgumentsFast(_ expressions: [LiquidExpression]) async throws -> [RuntimeValue] {
        switch expressions.count {
        case 0:
            return []
        case 1:
            return [try await evaluateFilterArgumentFast(expressions[0])]
        default:
            var args: [RuntimeValue] = []
            args.reserveCapacity(expressions.count)
            for expression in expressions {
                args.append(try await evaluateFilterArgumentFast(expression))
            }
            return args
        }
    }

    internal func evaluateFilterArguments(_ expressions: [LiquidExpression]) async throws -> [RuntimeValue] {
        switch expressions.count {
        case 0:
            return []
        case 1:
            return [try await evaluateExpression(expressions[0])]
        default:
            var args: [RuntimeValue] = []
            args.reserveCapacity(expressions.count)
            for expression in expressions {
                args.append(try await evaluateExpression(expression))
            }
            return args
        }
    }

    // MARK: - Filter Argument Validation

    internal static let filterArgCounts: [String: (min: Int, max: Int)] = [
        // Zero-arg filters
        "abs": (0, 0), "capitalize": (0, 0), "downcase": (0, 0), "upcase": (0, 0),
        "ceil": (0, 0), "floor": (0, 0),
        "strip": (0, 0), "lstrip": (0, 0), "rstrip": (0, 0),
        "escape": (0, 0), "escape_once": (0, 0),
        "strip_html": (0, 0), "strip_newlines": (0, 0), "newline_to_br": (0, 0),
        "url_encode": (0, 0), "url_decode": (0, 0),
        "base64_decode": (0, 0), "base64_encode": (0, 0),
        "base64_url_safe_decode": (0, 0), "base64_url_safe_encode": (0, 0),
        "first": (0, 0), "last": (0, 0), "size": (0, 0),
        "reverse": (0, 0), "compact": (0, 1), "uniq": (0, 1),
        // Single-arg filters
        "append": (1, 1), "prepend": (1, 1),
        "remove": (1, 1), "remove_first": (1, 1), "remove_last": (1, 1),
        "split": (1, 1), "join": (0, 1),
        "plus": (1, 1), "minus": (1, 1), "times": (1, 1),
        "divided_by": (1, 1), "modulo": (1, 1),
        "at_least": (1, 1), "at_most": (1, 1),
        "map": (1, 1), "concat": (1, 1),
        // Multi-arg filters
        "replace": (1, 2), "replace_first": (1, 2), "replace_last": (2, 2),
        "slice": (1, 2), "truncate": (0, 2), "truncatewords": (0, 2),
        "round": (0, 1), "sort": (0, 1), "sort_natural": (0, 1),
        "date": (1, 1), "default": (0, 2), "sum": (0, 1),
        "where": (1, 2), "find": (1, 2), "find_index": (1, 2),
        "has": (0, 2), "reject": (1, 2),
    ]

    internal func validateFilterArgs(_ filterName: InlineString, args: [RuntimeValue]) throws {
        guard let (minArgs, maxArgs) = Self.filterArgCounts[filterName.string] else { return }
        if args.count < minArgs {
            if filterName.equals("split"), args.isEmpty {
                throw RenderError.custom("wrong number of arguments (given 1, expected 2)")
            }
            throw RenderError.undefinedFilter("\(filterName.string): expected at least \(minArgs) argument(s), got \(args.count)")
        }
        if args.count > maxArgs {
            throw RenderError.undefinedFilter("\(filterName.string): expected at most \(maxArgs) argument(s), got \(args.count)")
        }
    }

    internal func applyFilterInternal(filterName: InlineString, to value: RuntimeValue, args: [RuntimeValue]) async throws -> RuntimeValue {
        // Validate argument count
        try validateFilterArgs(filterName, args: args)
        if filterName.equals("upcase") {
            return .string(stringify(value).uppercased())
        }
        if filterName.equals("downcase") {
            return .string(stringify(value).lowercased())
        }
        if filterName.equals("capitalize") {
            return .string(String(String.UnicodeScalarView(stringify(value).unicodeScalars.prefix(1))).capitalized + String(String.UnicodeScalarView(stringify(value).unicodeScalars.dropFirst())).lowercased())
        }
        if filterName.equals("size") {
            return .integer(getSize(value))
        }
        if filterName.equals("first") {
            return getFirst(value)
        }
        if filterName.equals("last") {
            return getLast(value)
        }
        if filterName.equals("strip") {
            return .string(stringify(value).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if filterName.equals("join") {
            let separator: String
            if args.isEmpty { separator = " " }
            else { separator = try joinSeparator(args[0]) }
            return try .string(joinArray(value, separator: separator))
        }
        if filterName.equals("split") {
            return applySplitFilter(value, separator: args.first ?? .null)
        }
        if filterName.equals("reverse") {
            return reverseValue(value)
        }
        if filterName.equals("append") {
            let suffix = args.first ?? ""
            return .string(stringify(value) + stringify(suffix))
        }
        if filterName.equals("prepend") {
            let prefix = args.first ?? ""
            return .string(stringify(prefix) + stringify(value))
        }
        if filterName.equals("plus") {
            let addend = args.first ?? .integer(0)
            return try add(value, addend)
        }
        if filterName.equals("minus") {
            let subtrahend = args.first ?? .integer(0)
            return try subtract(value, subtrahend)
        }
        if filterName.equals("times") {
            let multiplier = args.first ?? .integer(1)
            return try multiply(value, multiplier)
        }
        if filterName.equals("divided_by") {
            let divisor = args.first ?? .integer(1)
            return try divide(value, divisor)
        }
        if filterName.equals("modulo") {
            let divisor = args.first ?? .integer(1)
            return try modulo(value, divisor)
        }
        if filterName.equals("round") {
            let precision = args.first.flatMap(integerValue)?.clampedCount ?? 0
            return roundNumber(value, precision: precision)
        }
        if filterName.equals("ceil") {
            if value.isInteger { return value }
            return try .integer(checkedInteger(ceil(numericValue(value) ?? 0)))
        }
        if filterName.equals("floor") {
            if value.isInteger { return value }
            return try .integer(checkedInteger(floor(numericValue(value) ?? 0)))
        }
        if filterName.equals("raw") {
            // Mark string as safe HTML that should not be escaped
            return .safeHTML(SafeHTML(stringify(value, escape: false)))
        }
        if filterName.equals("escape") {
            // Explicitly escape HTML
            return .string(HTMLEscape.escape(stringify(value, escape: false)))
        }
        if filterName.equals("escape_once") {
            // Escape HTML but don't double-escape already escaped entities
            let str = stringify(value, escape: false)
            return .string(HTMLEscape.escapeOnce(str))
        }
        if filterName.equals("truncate") {
            if value.isNull { return .null }
            let length: Int64
            if let firstArg = args.first {
                guard !(firstArg.isDouble), !(firstArg.isBool), let coerced = integerValue(firstArg) else {
                    throw RenderError.custom("invalid integer")
                }
                length = coerced
            } else {
                length = 50
            }
            let ending: String
            if let secondArg = args.dropFirst().first {
                ending = secondArg.isNull ? "" : stringify(secondArg)
            } else {
                ending = "..."
            }
            return .string(truncateString(stringify(value, escape: false), length: length, ending: ending))
        }
        if filterName.equals("truncatewords") {
            if value.isNull { return .null }
            let count: Int64
            if let firstArg = args.first {
                guard !(firstArg.isDouble), !(firstArg.isBool), let coerced = integerValue(firstArg) else {
                    throw RenderError.custom("invalid integer")
                }
                count = max(coerced, 1)
            } else {
                count = 15
            }
            let ending: String
            if let secondArg = args.dropFirst().first {
                ending = secondArg.isNull ? "" : stringify(secondArg)
            } else {
                ending = "..."
            }
            return .string(truncateWords(stringify(value, escape: false), count: count, ending: ending))
        }
        if filterName.equals("strip_html") {
            return .string(stripHTML(stringify(value, escape: false)))
        }
        if filterName.equals("strip_newlines") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: ""))
        }
        if filterName.equals("newline_to_br") {
            // Replace \r\n, \n, or \r with <br />\n — order matters to avoid double-conversion
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n", with: "<br />\n"))
        }
        if filterName.equals("url_encode") {
            let str = stringify(value, escape: false)
            // Shopify uses form-encoding: spaces become +, @ and ! are encoded
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            guard let encoded = str.addingPercentEncoding(withAllowedCharacters: allowed) else { return .string(str) }
            return .string(encoded.replacingOccurrences(of: "%20", with: "+"))
        }
        if filterName.equals("url_decode") {
            let str = stringify(value, escape: false)
            // Shopify decodes + as space (form-encoding)
            let plusDecoded = str.replacingOccurrences(of: "+", with: " ")
            return .string(plusDecoded.removingPercentEncoding ?? plusDecoded)
        }
        if filterName.equals("base64_encode") {
            let str = stringify(value, escape: false)
            return .string(str.data(using: .utf8)?.base64EncodedString() ?? str)
        }
        if filterName.equals("base64_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_decode")
            }
            let str = stringify(value, escape: false)
            guard let data = Data(base64Encoded: str),
                  let decoded = String(data: data, encoding: .utf8) else { return .string(str) }
            return .string(decoded)
        }
        if filterName.equals("lstrip") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))
        }
        if filterName.equals("rstrip") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression))
        }
        if filterName.equals("abs") {
            if let intVal = value.int64Value {
                guard intVal != Int64.min else { throw LiquidError.invalidValue("Integer overflow") }
                return .integer(Swift.abs(intVal))
            }
            if let double = value.doubleValue { return .number(Swift.abs(double)) }
            let a = abs(numericValue(value) ?? 0)
            return a == a.rounded(.towardZero) ? .integer(try checkedInteger(a)) : .number(a)
        }
        if filterName.equals("at_least") {
            if let l = value.int64Value, let r = args.first.int64Value { return .integer(Swift.max(l, r)) }
            let r = Swift.max(numericValue(value) ?? 0, args.first.flatMap(numericValue) ?? 0)
            return r == r.rounded(.towardZero) ? .integer(try checkedInteger(r)) : .number(r)
        }
        if filterName.equals("at_most") {
            if let l = value.int64Value, let r = args.first.int64Value { return .integer(Swift.min(l, r)) }
            let r = Swift.min(numericValue(value) ?? 0, args.first.flatMap(numericValue) ?? 0)
            return r == r.rounded(.towardZero) ? .integer(try checkedInteger(r)) : .number(r)
        }
        if filterName.equals("date") {
            guard let format = args.first else { throw RenderError.undefinedFilter("date: missing required format argument") }
            return try formatDate(value, format: stringify(format))
        }
        if filterName.equals("json") {
            return try jsonEncode(value)
        }
        if filterName.equals("where") {
            return try whereFilter(value, args: args)
        }
        if filterName.equals("map") {
            return try mapFilter(value, args: args)
        }
        if filterName.equals("concat") {
            let left: [RuntimeValue]
            if let arr = value.arrayValue { left = arr }
            else if value.isNull { left = [] }
            else if let s = value.stringValue, s.isEmpty { left = [] }
            else { left = [value] }
            let rightArgument = systemPrimary(args.first ?? .null)
            guard let right = rightArgument.arrayValue else {
                throw RenderError.typeError(expected: "array", actual: "\(rightArgument.legacyTypeName)", operation: "concat")
            }
            return .array(left + right)
        }
        if filterName.equals("sort") {
            return try sortFilter(value, args: args)
        }
        if filterName.equals("sort_natural") {
            return try sortNaturalFilter(value, args: args)
        }
        if filterName.equals("sum") {
            let property = args.first.stringValue
            return try sumValues(value, property: property)
        }
        if filterName.equals("remove") {
            guard let target = args.first else { return value }
            let text = stringify(value), search = stringify(target)
            return .string(search.isEmpty ? text : literalReplacingOccurrences(in: text, of: search, with: ""))
        }
        if filterName.equals("remove_first") {
            guard let target = args.first else { return value }
            let str = stringify(value)
            let sub = stringify(target)
            if let range = str.range(of: sub, options: .literal) {
                return .string(str.replacingCharacters(in: range, with: ""))
            }
            return .string(str)
        }
        if filterName.equals("replace") {
            guard !args.isEmpty else { return value }
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            let str = stringify(value)
            if search.isEmpty {
                // Replace empty string: insert replacement between every character
                return .string(replacement + str.unicodeScalars.map { String($0) }.joined(separator: replacement) + replacement)
            }
            return .string(literalReplacingOccurrences(in: str, of: search, with: replacement))
        }
        if filterName.equals("replace_first") {
            guard !args.isEmpty else { return value }
            let str = stringify(value)
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            if search.isEmpty {
                return .string(replacement + str)  // Insert at beginning
            }
            if let range = str.range(of: search, options: .literal) {
                return .string(str.replacingCharacters(in: range, with: replacement))
            }
            return .string(str)
        }
        if filterName.equals("replace_last") {
            guard !args.isEmpty else { return value }
            let str = stringify(value)
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            if search.isEmpty {
                return .string(str + replacement)  // Insert at end
            }
            if let range = str.range(of: search, options: [.backwards, .literal]) {
                return .string(str.replacingCharacters(in: range, with: replacement))
            }
            return .string(str)
        }
        if filterName.equals("slice") {
            guard let firstArg = args.first else { return value }
            // Float arguments are errors in Shopify Liquid
            if firstArg.isDouble || isFloatLike(firstArg) {
                throw RenderError.custom("invalid integer")
            }
            if firstArg.isNull {
                throw RenderError.custom("invalid integer")
            }
            guard let rawOffset = integerValue(firstArg) else {
                throw RenderError.custom("invalid integer")
            }
            // Second arg: NSNull/undefined → default to 1; float → error
            var length: Int64 = 1
            if args.count > 1 {
                let secondArg = args[1]
                if secondArg.isDouble || isFloatLike(secondArg) {
                    throw RenderError.custom("invalid integer")
                }
                if secondArg.isNull {
                    // NSNull → default to 1
                } else {
                    guard let secondLength = integerValue(secondArg) else {
                        throw RenderError.custom("invalid integer")
                    }
                    length = secondLength
                }
            }

            // Array slice
            // Offsets are computed in Int64 and narrowed only after the bounds check.
            if let array = value.arrayValue {
                let size = array.count.liquidInteger
                var offset = rawOffset
                if offset < 0 { offset = size + offset }
                guard offset >= 0, offset < size, length > 0 else { return .null }
                let endOffset = offset + min(length, size - offset)
                return .array(Array(array[Int(offset) ..< Int(endOffset)]))
            }

            // String slice
            let str = stringify(value).unicodeScalars
            let size = str.count.liquidInteger
            var offset = rawOffset
            if offset < 0 { offset = size + offset }
            guard offset >= 0, offset < size, length > 0 else { return "" }
            let startIdx = str.index(str.startIndex, offsetBy: Int(offset))
            let endOffset = offset + min(length, size - offset)
            guard endOffset > offset else { return "" }
            let endIdx = str.index(str.startIndex, offsetBy: Int(endOffset))
            return .string(String(String.UnicodeScalarView(str[startIdx ..< endIdx])))
        }
        if filterName.equals("limit") {
            guard let array = value.arrayValue,
                  let limit = args.first else { return value }
            let count = integerValue(limit)?.clampedCount ?? 0
            return .array(Array(array.prefix(count)))
        }
        if filterName.equals("offset") {
            guard let array = value.arrayValue,
                  let offset = args.first else { return value }
            let skip = integerValue(offset)?.clampedCount ?? 0
            return .array(Array(array.dropFirst(skip)))
        }
        if filterName.equals("default") {
            // Return default value if input is nil, empty, or false
            let defaultValue = args.first ?? ""
            return isNilOrEmpty(value) ? defaultValue : value
        }
        if filterName.equals("uniq") {
            return try uniqueArray(value, key: args.first.stringValue)
        }
        if filterName.equals("compact") {
            return compactArray(value, key: args.first.stringValue)
        }
        if filterName.equals("slugify") {
            let str = stringify(value)
            // Simple slugification: lowercase, replace spaces with hyphens
            return .string(str.lowercased()
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "_", with: "-")
                .filter { $0.isLetter || $0.isNumber || $0 == "-" })
        }

        // MARK: Base64 filters
        if filterName.equals("base64_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_decode")
            }
            let str = stringify(value, escape: false)
            guard let data = Data(base64Encoded: str) else { return .string(str) }
            return .string(String(data: data, encoding: .utf8) ?? str)
        }
        if filterName.equals("base64_encode") {
            let str = stringify(value)
            return .string(Data(str.utf8).base64EncodedString())
        }
        if filterName.equals("base64_url_safe_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_url_safe_decode")
            }
            var str = stringify(value, escape: false)
            // Convert URL-safe base64 to standard base64
            str = str.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            // Add padding if needed
            let remainder = str.count % 4
            if remainder > 0 {
                str += String(repeating: "=", count: 4 - remainder)
            }
            guard let data = Data(base64Encoded: str) else { return .string(stringify(value)) }
            return .string(String(data: data, encoding: .utf8) ?? stringify(value))
        }
        if filterName.equals("base64_url_safe_encode") {
            let str = stringify(value)
            return .string(Data(str.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_"))
        }

        // MARK: Array search filters (find, find_index, has, reject)
        if filterName.equals("find") {
            // String input: check substring containment
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                if args.count > 1 {
                    // Two-arg: find(key, value) — check if contains key AND key == value
                    let target = stringify(args[1])
                    if str.contains(search) && search == target { return .string(str) }
                } else {
                    if str.contains(search) { return .string(str) }
                }
                return .null
            }
            // Wrap dict input as single-element array
            let array: [RuntimeValue]
            if let arr = value.arrayValue { array = arr }
            else if isDictLike(value) { array = [value] }
            else { return .null }

            let property = args.first.stringValue
            let hasTarget = args.count > 1 && !(args[1].isNull)
            if let property {
                // Check for mixed arrays (has BOTH dict and non-dict items) — return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }

                if hasDicts {
                    // Array of hashes: property-based search
                    for item in array {
                        guard isDictLike(item) else { continue }
                        if hasTarget {
                            if areValuesEqual(dictValue(item, forKey: property), args[1]) { return item }
                        } else {
                            if let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) { return item }
                        }
                    }
                } else {
                    // Non-dict array: must be pure strings (no nil/bool/int mixed in)
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString { return .null }
                    // Array of strings: substring matching
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue {
                            if hasTarget {
                                if areValuesEqual(.string(str), args[1]) { return item }
                            } else {
                                if str.contains(property) { return item }
                            }
                        }
                    }
                }
            } else if hasTarget {
                let target = args[1]
                for item in array {
                    if areValuesEqual(item, target) { return item }
                }
            }
            return .null
        }
        if filterName.equals("find_index") {
            // String input: check substring containment — must come before array cast
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                if args.count > 1 {
                    let target = stringify(args[1])
                    if str.contains(search) && search == target { return .integer(Int64(0)) }
                } else {
                    if str.contains(search) { return .integer(Int64(0)) }
                }
                return .null
            }

            let array: [RuntimeValue]
            if let arr = value.arrayValue { array = arr }
            else if isDictLike(value) { array = [value] }
            else { return .null }

            let property = args.first.stringValue
            let hasTarget = args.count > 1 && !(args[1].isNull)
            if let property {
                // Check for mixed arrays — return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }

                if hasDicts {
                    for (index, item) in array.enumerated() {
                        guard isDictLike(item) else { continue }
                        if hasTarget {
                            if areValuesEqual(dictValue(item, forKey: property), args[1]) { return .integer(index.liquidInteger) }
                        } else {
                            if let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) { return .integer(index.liquidInteger) }
                        }
                    }
                } else {
                    // Non-dict array: must be pure strings (no nil/bool/int mixed in)
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString { return .null }
                    // String array: substring matching
                    for (index, item) in array.enumerated() {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue {
                            if hasTarget {
                                if areValuesEqual(.string(str), args[1]) { return .integer(index.liquidInteger) }
                            } else {
                                if str.contains(property) { return .integer(index.liquidInteger) }
                            }
                        }
                    }
                }
            } else if hasTarget {
                let target = args[1]
                for (index, item) in array.enumerated() {
                    if areValuesEqual(item, target) { return .integer(index.liquidInteger) }
                }
            }
            return .null
        }
        if filterName.equals("has") {
            // String input: check substring containment
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                return .bool(str.contains(search))
            }
            // Hash input: check if key exists with matching value
            if isDictLike(value) {
                if let key = args.first.stringValue {
                    // Use truthiness check when second arg is nil/NSNull
                    let hasTarget = args.count >= 2 && !(args[1].isNull)
                    if hasTarget {
                        // Strict type comparison (no int-string coercion)
                        let dictVal = dictValue(value, forKey: key)
                        let target = args[1]
                        // Strict: Int vs String never equal
                        if (dictVal.isInteger && target.isString) || (dictVal.isString && target.isInteger) {
                            return false
                        }
                        return .bool(areValuesEqual(dictVal, target))
                    } else {
                        // has('key'): check if dict has truthy value for key
                        if let val = dictValue(value, forKey: key), !(val.isNull) { return .bool(isTruthy(val)) }
                        return false
                    }
                }
                return false
            }
            guard let array = value.arrayValue else { return false }

            if args.count >= 2, let property = args[0].stringValue {
                // has(key, value): check if any item[key] == value
                // Mixed arrays (has BOTH dict and non-dict items) → return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }
                let target = args[1]
                for item in array {
                    if isDictLike(item) {
                        if areValuesEqual(dictValue(item, forKey: property), target) { return true }
                    }
                }
                return false
            }

            if args.count == 1 {
                let arg = args[0]
                if let property = arg.stringValue {
                    // has('key'): check if any item has truthy value for key
                    let hasDicts = array.contains { isDictLike($0) }
                    let hasNonDict = array.contains { !isDictLike($0) }
                    if hasDicts && hasNonDict { return .null }
                    if hasDicts {
                        for item in array {
                            if isDictLike(item),
                               let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) {
                                return true
                            }
                        }
                        return false
                    }
                    // Arrays with non-string/non-dict elements → return nil or throw
                    let hasNonStringNonDict = array.contains { !(systemPrimary($0).isString) && !isDictLike($0) && !(systemPrimary($0).isNull) }
                    if hasNonStringNonDict {
                        // Pure int arrays → throw; mixed arrays → return nil
                        let allInts = array.allSatisfy { systemPrimary($0).isInteger }
                        if allInts {
                            throw RenderError.typeError(expected: "string or hash", actual: "int array", operation: "has")
                        }
                        return .null
                    }
                    // String array: substring matching
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue, str.contains(property) { return true }
                    }
                    return false
                } else {
                    // has(non-string): all-primitive arrays with string arg → throw
                    // For numeric arg, check value containment
                    for item in array {
                        if areValuesEqual(item, arg) { return true }
                    }
                    return false
                }
            }

            return false
        }
        if filterName.equals("reject") {
            if args.first.isNull {
                let items: [RuntimeValue]
                if let array = value.arrayValue { items = flattenArray(array) }
                else if value.isNull { items = [] }
                else { items = [value] }
                for item in items {
                    try budget.step()
                    if isDictLike(item) || (boxedStringContextEnabled && item.isHostString) || (hostOpaqueContextEnabled && item.isHostOpaque) { continue } // A missing key selects nil.
                    if systemPrimary(item).isString || systemPrimary(item).isInteger {
                        throw RenderError.custom("cannot select the property ''")
                    }
                    // Ruby stops the entire selection on the first value without
                    // a subscript method; later items are not inspected.
                    return .null
                }
                return .array(items)
            }
            // Hash input → return array of single-entry dicts (for nested for-loop iteration)
            if let pairs = orderedDictPairs(value) {
                let firstArg = args.first
                let property = firstArg.stringValue
                let targetArg: RuntimeValue? = args.count > 1 ? args[1] : nil
                let hasTarget = args.count > 1 && !(targetArg.isNull)

                if let property {
                    let propVal = dictValue(value, forKey: property)
                    let shouldReject: Bool
                    if hasTarget {
                        shouldReject = areValuesEqual(propVal, targetArg)
                    } else {
                        // reject: 'key' → reject if hash has truthy value for key
                        shouldReject = propVal != nil && !(propVal.isNull) && isTruthy(propVal!)
                    }
                    if shouldReject {
                        return RuntimeValue.array([])
                    }
                }
                // Not rejected — return array of single-entry OrderedDictionaries
                // so {% for itm in obj %} iterates each entry as a key-value pair
                return .array(pairs.map { (key, val) in
                    .object(RuntimeObject(uniqueKeysWithValues: [(key, val)]))
                })
            }
            // Wrap string input as single-element array, flatten nested arrays
            let array: [RuntimeValue]
            if let arr = value.arrayValue {
                array = flattenArray(arr)
            } else if let str = value.stringValue, !str.isEmpty {
                array = [.string(str)]
            } else {
                return RuntimeValue.array([])
            }
            let firstArg = args.first
            let property = firstArg.stringValue
            // Treat NSNull second arg as undefined → truthy check
            let targetArg: RuntimeValue? = args.count > 1 ? args[1] : nil
            let hasTarget = args.count > 1 && !(targetArg.isNull)

            if hostOpaqueContextEnabled, array.contains(where: { $0.isHostOpaque }),
               array.allSatisfy({ $0.isHostOpaque || (boxedStringContextEnabled && $0.isHostString) || isDictLike($0) || systemPrimary($0).isString }), let property {
                var retained: [RuntimeValue] = []
                for item in array {
                    try budget.step()
                    let value: RuntimeValue?
                    if item.isHostOpaque {
                        value = getObjectProperty(item, key: property)
                    } else if boxedStringContextEnabled && item.isHostString {
                        value = ScalarKey(property) == ScalarKey("to_liquid") ? item : nil
                    } else if isDictLike(item) {
                        value = dictValue(item, forKey: property)
                    } else if let string = systemPrimary(item).stringValue {
                        value = string.range(of: property, options: .literal) == nil ? nil : .string(property)
                    } else {
                        value = nil
                    }
                    let selected = hasTarget ? areValuesEqual(value, targetArg) : value.map { isTruthy($0) } ?? false
                    if !selected { retained.append(item) }
                }
                return .array(retained)
            }

            // For non-dict arrays
            if property == nil || !array.contains(where: { isDictLike($0) }) {
                // For string arrays, do substring matching
                if let searchStr = property {
                    // If array has non-string items (nil, bool, int), throw or return empty
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString {
                        if array.contains(where: { systemPrimary($0).isInteger }) {
                            throw RenderError.typeError(expected: "string or hash", actual: "Int", operation: "reject")
                        }
                        return RuntimeValue.array([])
                    }
                    var result: [RuntimeValue] = []
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { result.append(item) }
                        else if let str = systemPrimary(item).stringValue {
                            if !str.contains(searchStr) { result.append(item) }
                        } else {
                            result.append(item)
                        }
                    }
                    return .array(result)
                }
                return .array(array)
            }

            guard let property else { return .array(array) }
            return .array(array.filter { item in
                guard isDictLike(item) else { return true }  // Keep non-dict items
                let propVal = dictValue(item, forKey: property)
                if hasTarget {
                    return !areValuesEqual(propVal, targetArg)
                } else {
                    // Keep items where property is falsy (nil, null, false, 0)
                    guard let val = propVal else { return true }  // missing key → keep
                    if val.isNull { return true }
                    return !isTruthy(val)
                }
            })
        }

        if filterName.equals("squish") {
            return .string(stringify(value).split(whereSeparator: { $0.isWhitespace }).joined(separator: " "))
        }
        if filterName.equals("remove_last") {
            let string = stringify(value)
            let target = args.first.map { stringify($0) } ?? ""
            guard !target.isEmpty, let range = string.range(of: target, options: [.backwards, .literal]) else { return .string(string) }
            var result = string; result.removeSubrange(range); return .string(result)
        }
        if !configuration.strictMode { return value }
        throw RenderError.undefinedFilter(filterName.string)
    }
}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    internal func applyFilter(_ filter: Filter, to value: RuntimeValue, isChained: Bool = false, chainPosition: Int = 0) throws -> RuntimeValue {
        return try applyFilterFast(filter, to: value)
    }

    @inline(__always)
    internal func applyFilterFast(_ filter: Filter, to input: RuntimeValue) throws -> RuntimeValue {
        let value = try applyFilterCore(filter, to: input)
        assertLiquidIntegerDomain(value, filter.name.string)
        if let number = value.doubleValue, !number.isFinite {
            if input.isNonFinite { return .nonFinite(RuntimeNonFinite(value: number)) }
            throw LiquidError.invalidValue("Arithmetic produced a non-finite number")
        }
        if let text = value.stringValue { try budget.output(text) }
        return value
    }

    internal func applyFilterCore(_ filter: Filter, to input: RuntimeValue) throws -> RuntimeValue {
        try budget.step()
        guard standardFilterNames.contains(filter.name.string) else {
            if let custom = customFilters[ScalarKey(filter.name.string)] {
                return try applyCustomFilter(custom, syntax: filter, input: input)
            }
            if configuration.strictMode { throw RenderError.undefinedFilter(filter.name.string) }
            return input
        }
        if filter.name.equals("h") { return try applyFilterCore(Filter(name: "escape", arguments: filter.arguments, namedArguments: filter.namedArguments), to: input) }
        if hostOpaqueContextEnabled, input.isHostOpaque {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               filter.name.equals("first") || filter.name.equals("last") { return .null }
            let collectionFilters: Set<String> = ["reverse", "sort", "sort_natural", "concat", "compact", "uniq", "map", "where", "reject", "find", "find_index", "has"]
            if collectionFilters.contains(filter.name.string) {
                return try applyFilterCore(filter, to: .array([input]))
            }
        }
        if hostNodeContextEnabled, input.isHostNode {
            if filter.name.equals("size"), filter.arguments.isEmpty, filter.namedArguments.isEmpty { return .integer(Int64(0)) }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                _ = try evaluateFilterArgumentsFast(filter.arguments)
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try evaluateExpression(allow)
                }
                return input
            }
            if Self.hostNodeNumericFilters.contains(filter.name.string) {
                return try applyFilterCore(filter, to: .integer(0))
            }
        }
        if hostSequenceContextEnabled, let sequence = input.hostSequenceValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty {
                if filter.name.equals("size") { return .integer(sequence.values.count.liquidInteger) }
                if filter.name.equals("first") { return sequence.values.first ?? .null }
                if filter.name.equals("last") { return sequence.values.last ?? .null }
            }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                _ = try evaluateFilterArgumentsFast(filter.arguments)
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try evaluateExpression(allow)
                }
                return input
            }
            let arrayFilters: Set<String> = ["join", "reverse", "sort", "sort_natural", "uniq", "compact", "map", "where", "reject", "find", "find_index", "has", "sum", "concat"]
            if arrayFilters.contains(filter.name.string) {
                return try applyFilterCore(filter, to: .array(sequence.values))
            }
        }
        if boxedStringContextEnabled, let boxed = input.hostStringValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty {
                if filter.name.equals("size") { return .integer(Int64(0)) }
                if filter.name.equals("first") || filter.name.equals("last") { return .null }
            }
            if filter.name.equals("default"), filter.arguments.count <= 2 {
                let fallback: RuntimeValue = filter.arguments.isEmpty ? "" : try evaluateFilterArgumentFast(filter.arguments[0])
                var allowFalse = false
                if filter.arguments.count == 2 {
                    let options = try evaluateFilterArgumentFast(filter.arguments[1])
                    if let option = dictValue(options, forKey: "allow_false") { allowFalse = isTruthy(option) }
                }
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    allowFalse = isTruthy(try evaluateExpression(allow))
                }
                return boxed.value == nil && !allowFalse ? fallback : input
            }
            if let text = boxed.value, filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               filter.name.equals("base64_decode") || filter.name.equals("base64_url_safe_decode") {
                let urlSafe = filter.name.equals("base64_url_safe_decode")
                let normalized = urlSafe ? text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") : text
                let padding = urlSafe && !normalized.contains("=") ? (4 - normalized.utf8.count % 4) % 4 : 0
                let padded = normalized + String(repeating: "=", count: padding)
                guard let decoded = Data(base64Encoded: padded) else {
                    throw RenderError.custom("invalid base64 provided to \(filter.name.string)")
                }
                let canonical = decoded.base64EncodedString()
                let expected = urlSafe && !normalized.contains("=") ? canonical.trimmingCharacters(in: CharacterSet(charactersIn: "=")) : canonical
                guard normalized == expected else {
                    throw RenderError.custom("invalid base64 provided to \(filter.name.string)")
                }
                guard let result = String(data: decoded, encoding: .utf8) else {
                    throw LiquidError.invalidValue("Decoded boxed string is not valid UTF-8")
                }
                return .string(result)
            }
            if filter.namedArguments.isEmpty {
                let name = filter.name.string
                if ["reverse", "sort", "sort_natural", "concat"].contains(name) {
                    return try applyFilterCore(filter, to: .array([input]))
                }
                if ["compact", "uniq", "map", "where", "reject", "find", "find_index", "has"].contains(name) {
                    let evaluated = try evaluateFilterArgumentsFast(filter.arguments)
                    let args = evaluated.map { systemPrimary($0) }
                    try validateFilterArgs(filter.name, args: args)
                    switch name {
                    case "compact": return args.first == nil || args.first.isNull ? .array([input]) : RuntimeValue.array([])
                    case "uniq": return boxed.value == nil && args.first != nil && !(args.first.isNull) ? .null : .array([input])
                    case "map": return .array([(args.first.stringValue == "to_liquid" ? input : .null)])
                    case "where": return RuntimeValue.array([])
                    case "reject": return .array([input])
                    case "find", "find_index": return .null
                    case "has": return false
                    default: break
                    }
                }
            }
            if boxed.value == nil && (Self.inspectingStringFilters.contains(filter.name.string) ||
                ["split", "slice", "join", "date", "base64_decode", "base64_url_safe_decode"].contains(filter.name.string)) {
                throw LiquidError.invalidValue("A boxed string without a value cannot be converted to text")
            }
        }
        if input.isHostNumber {
            if filter.name.equals("size"), filter.arguments.isEmpty, filter.namedArguments.isEmpty { return .integer(Int64(0)) }
            if filter.name.equals("default"), filter.arguments.count == 1 {
                _ = try evaluateFilterArgumentFast(filter.arguments[0])
                if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                    _ = try evaluateExpression(allow)
                }
                return input
            }
        }
        if let boxed = input.hostBooleanValue, filter.name.equals("default"), filter.arguments.count == 1 {
            let fallback = try evaluateFilterArgumentFast(filter.arguments[0])
            if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value,
               systemPrimary(try evaluateExpression(allow)).boolValue == true { return input }
            return boxed.value ? input : fallback
        }
        if let wrapped = input.systemValue, filter.name.equals("default"), !filter.arguments.isEmpty {
            let fallback = try evaluateFilterArgumentFast(filter.arguments[0])
            if let allow = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value,
               systemPrimary(try evaluateExpression(allow)).boolValue == true {
                return wrapped.primary.isNull || (wrapped.primary.stringValue)?.isEmpty == true ? fallback : input
            }
            return isNilOrEmpty(wrapped.primary) ? fallback : input
        }
        let value: RuntimeValue
        let primary = systemPrimary(input)
        if let range = primary.rangeValue {
            if filter.arguments.isEmpty, filter.namedArguments.isEmpty,
               let result = range.commandValue(for: filter.name.string) { return .integer(result) }
            let arrayFilters: Set<String> = ["join", "first", "last", "size", "sort", "sort_natural", "reverse", "map", "where", "reject", "find", "find_index", "has", "sum", "uniq", "compact", "concat"]
            value = arrayFilters.contains(filter.name.string) ? .array(range.values) : .string(range.description)
        } else if Self.inspectingStringFilters.contains(filter.name.string),
                  primary.isArray || isDictLike(primary) {
            value = try .string(rubyInspect(primary))
        } else { value = primary }

        // Handle default filter with allow_false named argument
        if filter.name.equals("default"), !filter.namedArguments.isEmpty {
            let defaultValue = filter.arguments.isEmpty ? "" : try evaluateFilterArgumentFast(filter.arguments[0])
            if let allowFalseExpr = filter.namedArguments.first(where: { $0.name == "allow_false" })?.value {
                let allowFalse = systemPrimary(try evaluateExpression(allowFalseExpr))
                if allowFalse.boolValue == true {
                    // Preserve false while still treating all empty containers
                    // as empty, as in Shopify's default filter.
                    if let boolean = value.boolValue, !boolean { return value }
                    return isNilOrEmpty(value) ? defaultValue : value
                }
            }
            return isNilOrEmpty(value) ? defaultValue : value
        }

        switch filter.arguments.count {
        case 0:
            if let builtinKind = filter.builtinKind,
               let result = try applyBuiltinFilterWithoutArguments(kind: builtinKind, to: value) {
                return result
            }
            return try applyFilterInternal(filterName: filter.name, to: value, args: [])
        case 1:
            let argument: RuntimeValue
            if let literalArgument = filter.singleLiteralIntegerArgument {
                argument = .integer(Int64(literalArgument))
            } else {
                let evaluated = try evaluateFilterArgumentFast(filter.arguments[0])
                argument = filter.name.equals("default") ? evaluated : filterArgumentPrimary(evaluated, name: filter.name)
            }
            if let builtinKind = filter.builtinKind,
               let result = try applyBuiltinFilterSingleArgument(kind: builtinKind, to: value, argument: argument) {
                return result
            }
            return try applyFilterInternal(filterName: filter.name, to: value, args: [argument])
        default:
            let evaluated = try evaluateFilterArgumentsFast(filter.arguments)
            let args = filter.name.equals("default") ? evaluated : evaluated.map { filterArgumentPrimary($0, name: filter.name) }
            return try applyFilterInternal(filterName: filter.name, to: value, args: args)
        }
    }

    @inline(__always)
    internal func evaluateFilterArgumentFast(_ expression: LiquidExpression) throws -> RuntimeValue {
        switch expression {
        case .literal(let value):
            return try evaluateValue(value)
        case .variable(let name):
            return try ordinaryHostValue(context.getVariable(name.string) ?? .null)
        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                return value ?? .null
            }
            if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                return context.getVariable(path) ?? .null
            }
            return try evaluateExpressionFast(expression)
        default:
            return try evaluateExpressionFast(expression)
        }
    }

    @inline(__always)
    internal func evaluateFilterArgumentsFast(_ expressions: [LiquidExpression]) throws -> [RuntimeValue] {
        switch expressions.count {
        case 0:
            return []
        case 1:
            return [try evaluateFilterArgumentFast(expressions[0])]
        default:
            var args: [RuntimeValue] = []
            args.reserveCapacity(expressions.count)
            for expression in expressions {
                args.append(try evaluateFilterArgumentFast(expression))
            }
            return args
        }
    }

    internal func evaluateFilterArguments(_ expressions: [LiquidExpression]) throws -> [RuntimeValue] {
        switch expressions.count {
        case 0:
            return []
        case 1:
            return [try evaluateExpression(expressions[0])]
        default:
            var args: [RuntimeValue] = []
            args.reserveCapacity(expressions.count)
            for expression in expressions {
                args.append(try evaluateExpression(expression))
            }
            return args
        }
    }

    internal func applyFilterInternal(filterName: InlineString, to value: RuntimeValue, args: [RuntimeValue]) throws -> RuntimeValue {
        // Validate argument count
        try validateFilterArgs(filterName, args: args)
        if filterName.equals("upcase") {
            return .string(stringify(value).uppercased())
        }
        if filterName.equals("downcase") {
            return .string(stringify(value).lowercased())
        }
        if filterName.equals("capitalize") {
            return .string(String(String.UnicodeScalarView(stringify(value).unicodeScalars.prefix(1))).capitalized + String(String.UnicodeScalarView(stringify(value).unicodeScalars.dropFirst())).lowercased())
        }
        if filterName.equals("size") {
            return .integer(getSize(value))
        }
        if filterName.equals("first") {
            return getFirst(value)
        }
        if filterName.equals("last") {
            return getLast(value)
        }
        if filterName.equals("strip") {
            return .string(stringify(value).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if filterName.equals("join") {
            let separator: String
            if args.isEmpty { separator = " " }
            else { separator = try joinSeparator(args[0]) }
            return try .string(joinArray(value, separator: separator))
        }
        if filterName.equals("split") {
            return applySplitFilter(value, separator: args.first ?? .null)
        }
        if filterName.equals("reverse") {
            return reverseValue(value)
        }
        if filterName.equals("append") {
            let suffix = args.first ?? ""
            return .string(stringify(value) + stringify(suffix))
        }
        if filterName.equals("prepend") {
            let prefix = args.first ?? ""
            return .string(stringify(prefix) + stringify(value))
        }
        if filterName.equals("plus") {
            let addend = args.first ?? .integer(0)
            return try add(value, addend)
        }
        if filterName.equals("minus") {
            let subtrahend = args.first ?? .integer(0)
            return try subtract(value, subtrahend)
        }
        if filterName.equals("times") {
            let multiplier = args.first ?? .integer(1)
            return try multiply(value, multiplier)
        }
        if filterName.equals("divided_by") {
            let divisor = args.first ?? .integer(1)
            return try divide(value, divisor)
        }
        if filterName.equals("modulo") {
            let divisor = args.first ?? .integer(1)
            return try modulo(value, divisor)
        }
        if filterName.equals("round") {
            let precision = args.first.flatMap(integerValue)?.clampedCount ?? 0
            return roundNumber(value, precision: precision)
        }
        if filterName.equals("ceil") {
            if value.isInteger { return value }
            return try .integer(checkedInteger(ceil(numericValue(value) ?? 0)))
        }
        if filterName.equals("floor") {
            if value.isInteger { return value }
            return try .integer(checkedInteger(floor(numericValue(value) ?? 0)))
        }
        if filterName.equals("raw") {
            // Mark string as safe HTML that should not be escaped
            return .safeHTML(SafeHTML(stringify(value, escape: false)))
        }
        if filterName.equals("escape") {
            // Explicitly escape HTML
            return .string(HTMLEscape.escape(stringify(value, escape: false)))
        }
        if filterName.equals("escape_once") {
            // Escape HTML but don't double-escape already escaped entities
            let str = stringify(value, escape: false)
            return .string(HTMLEscape.escapeOnce(str))
        }
        if filterName.equals("truncate") {
            if value.isNull { return .null }
            let length: Int64
            if let firstArg = args.first {
                guard !(firstArg.isDouble), !(firstArg.isBool), let coerced = integerValue(firstArg) else {
                    throw RenderError.custom("invalid integer")
                }
                length = coerced
            } else {
                length = 50
            }
            let ending: String
            if let secondArg = args.dropFirst().first {
                ending = secondArg.isNull ? "" : stringify(secondArg)
            } else {
                ending = "..."
            }
            return .string(truncateString(stringify(value, escape: false), length: length, ending: ending))
        }
        if filterName.equals("truncatewords") {
            if value.isNull { return .null }
            let count: Int64
            if let firstArg = args.first {
                guard !(firstArg.isDouble), !(firstArg.isBool), let coerced = integerValue(firstArg) else {
                    throw RenderError.custom("invalid integer")
                }
                count = max(coerced, 1)
            } else {
                count = 15
            }
            let ending: String
            if let secondArg = args.dropFirst().first {
                ending = secondArg.isNull ? "" : stringify(secondArg)
            } else {
                ending = "..."
            }
            return .string(truncateWords(stringify(value, escape: false), count: count, ending: ending))
        }
        if filterName.equals("strip_html") {
            return .string(stripHTML(stringify(value, escape: false)))
        }
        if filterName.equals("strip_newlines") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: ""))
        }
        if filterName.equals("newline_to_br") {
            // Replace \r\n, \n, or \r with <br />\n — order matters to avoid double-conversion
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n", with: "<br />\n"))
        }
        if filterName.equals("url_encode") {
            let str = stringify(value, escape: false)
            // Shopify uses form-encoding: spaces become +, @ and ! are encoded
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            guard let encoded = str.addingPercentEncoding(withAllowedCharacters: allowed) else { return .string(str) }
            return .string(encoded.replacingOccurrences(of: "%20", with: "+"))
        }
        if filterName.equals("url_decode") {
            let str = stringify(value, escape: false)
            // Shopify decodes + as space (form-encoding)
            let plusDecoded = str.replacingOccurrences(of: "+", with: " ")
            return .string(plusDecoded.removingPercentEncoding ?? plusDecoded)
        }
        if filterName.equals("base64_encode") {
            let str = stringify(value, escape: false)
            return .string(str.data(using: .utf8)?.base64EncodedString() ?? str)
        }
        if filterName.equals("base64_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_decode")
            }
            let str = stringify(value, escape: false)
            guard let data = Data(base64Encoded: str),
                  let decoded = String(data: data, encoding: .utf8) else { return .string(str) }
            return .string(decoded)
        }
        if filterName.equals("lstrip") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))
        }
        if filterName.equals("rstrip") {
            return .string(stringify(value, escape: false)
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression))
        }
        if filterName.equals("abs") {
            if let intVal = value.int64Value {
                guard intVal != Int64.min else { throw LiquidError.invalidValue("Integer overflow") }
                return .integer(Swift.abs(intVal))
            }
            if let double = value.doubleValue { return .number(Swift.abs(double)) }
            let a = abs(numericValue(value) ?? 0)
            return a == a.rounded(.towardZero) ? .integer(try checkedInteger(a)) : .number(a)
        }
        if filterName.equals("at_least") {
            if let l = value.int64Value, let r = args.first.int64Value { return .integer(Swift.max(l, r)) }
            let r = Swift.max(numericValue(value) ?? 0, args.first.flatMap(numericValue) ?? 0)
            return r == r.rounded(.towardZero) ? .integer(try checkedInteger(r)) : .number(r)
        }
        if filterName.equals("at_most") {
            if let l = value.int64Value, let r = args.first.int64Value { return .integer(Swift.min(l, r)) }
            let r = Swift.min(numericValue(value) ?? 0, args.first.flatMap(numericValue) ?? 0)
            return r == r.rounded(.towardZero) ? .integer(try checkedInteger(r)) : .number(r)
        }
        if filterName.equals("date") {
            guard let format = args.first else { throw RenderError.undefinedFilter("date: missing required format argument") }
            return try formatDate(value, format: stringify(format))
        }
        if filterName.equals("json") {
            return try jsonEncode(value)
        }
        if filterName.equals("where") {
            return try whereFilter(value, args: args)
        }
        if filterName.equals("map") {
            return try mapFilter(value, args: args)
        }
        if filterName.equals("concat") {
            let left: [RuntimeValue]
            if let arr = value.arrayValue { left = arr }
            else if value.isNull { left = [] }
            else if let s = value.stringValue, s.isEmpty { left = [] }
            else { left = [value] }
            let rightArgument = systemPrimary(args.first ?? .null)
            guard let right = rightArgument.arrayValue else {
                throw RenderError.typeError(expected: "array", actual: "\(rightArgument.legacyTypeName)", operation: "concat")
            }
            return .array(left + right)
        }
        if filterName.equals("sort") {
            return try sortFilter(value, args: args)
        }
        if filterName.equals("sort_natural") {
            return try sortNaturalFilter(value, args: args)
        }
        if filterName.equals("sum") {
            let property = args.first.stringValue
            return try sumValues(value, property: property)
        }
        if filterName.equals("remove") {
            guard let target = args.first else { return value }
            let text = stringify(value), search = stringify(target)
            return .string(search.isEmpty ? text : literalReplacingOccurrences(in: text, of: search, with: ""))
        }
        if filterName.equals("remove_first") {
            guard let target = args.first else { return value }
            let str = stringify(value)
            let sub = stringify(target)
            if let range = str.range(of: sub, options: .literal) {
                return .string(str.replacingCharacters(in: range, with: ""))
            }
            return .string(str)
        }
        if filterName.equals("replace") {
            guard !args.isEmpty else { return value }
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            let str = stringify(value)
            if search.isEmpty {
                // Replace empty string: insert replacement between every character
                return .string(replacement + str.unicodeScalars.map { String($0) }.joined(separator: replacement) + replacement)
            }
            return .string(literalReplacingOccurrences(in: str, of: search, with: replacement))
        }
        if filterName.equals("replace_first") {
            guard !args.isEmpty else { return value }
            let str = stringify(value)
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            if search.isEmpty {
                return .string(replacement + str)  // Insert at beginning
            }
            if let range = str.range(of: search, options: .literal) {
                return .string(str.replacingCharacters(in: range, with: replacement))
            }
            return .string(str)
        }
        if filterName.equals("replace_last") {
            guard !args.isEmpty else { return value }
            let str = stringify(value)
            let search = stringify(args[0])
            let replacement = args.count >= 2 ? stringify(args[1]) : ""
            if search.isEmpty {
                return .string(str + replacement)  // Insert at end
            }
            if let range = str.range(of: search, options: [.backwards, .literal]) {
                return .string(str.replacingCharacters(in: range, with: replacement))
            }
            return .string(str)
        }
        if filterName.equals("slice") {
            guard let firstArg = args.first else { return value }
            // Float arguments are errors in Shopify Liquid
            if firstArg.isDouble || isFloatLike(firstArg) {
                throw RenderError.custom("invalid integer")
            }
            if firstArg.isNull {
                throw RenderError.custom("invalid integer")
            }
            guard let rawOffset = integerValue(firstArg) else {
                throw RenderError.custom("invalid integer")
            }
            // Second arg: NSNull/undefined → default to 1; float → error
            var length: Int64 = 1
            if args.count > 1 {
                let secondArg = args[1]
                if secondArg.isDouble || isFloatLike(secondArg) {
                    throw RenderError.custom("invalid integer")
                }
                if secondArg.isNull {
                    // NSNull → default to 1
                } else {
                    guard let secondLength = integerValue(secondArg) else {
                        throw RenderError.custom("invalid integer")
                    }
                    length = secondLength
                }
            }

            // Array slice
            // Offsets are computed in Int64 and narrowed only after the bounds check.
            if let array = value.arrayValue {
                let size = array.count.liquidInteger
                var offset = rawOffset
                if offset < 0 { offset = size + offset }
                guard offset >= 0, offset < size, length > 0 else { return .null }
                let endOffset = offset + min(length, size - offset)
                return .array(Array(array[Int(offset) ..< Int(endOffset)]))
            }

            // String slice
            let str = stringify(value).unicodeScalars
            let size = str.count.liquidInteger
            var offset = rawOffset
            if offset < 0 { offset = size + offset }
            guard offset >= 0, offset < size, length > 0 else { return "" }
            let startIdx = str.index(str.startIndex, offsetBy: Int(offset))
            let endOffset = offset + min(length, size - offset)
            guard endOffset > offset else { return "" }
            let endIdx = str.index(str.startIndex, offsetBy: Int(endOffset))
            return .string(String(String.UnicodeScalarView(str[startIdx ..< endIdx])))
        }
        if filterName.equals("limit") {
            guard let array = value.arrayValue,
                  let limit = args.first else { return value }
            let count = integerValue(limit)?.clampedCount ?? 0
            return .array(Array(array.prefix(count)))
        }
        if filterName.equals("offset") {
            guard let array = value.arrayValue,
                  let offset = args.first else { return value }
            let skip = integerValue(offset)?.clampedCount ?? 0
            return .array(Array(array.dropFirst(skip)))
        }
        if filterName.equals("default") {
            // Return default value if input is nil, empty, or false
            let defaultValue = args.first ?? ""
            return isNilOrEmpty(value) ? defaultValue : value
        }
        if filterName.equals("uniq") {
            return try uniqueArray(value, key: args.first.stringValue)
        }
        if filterName.equals("compact") {
            return compactArray(value, key: args.first.stringValue)
        }
        if filterName.equals("slugify") {
            let str = stringify(value)
            // Simple slugification: lowercase, replace spaces with hyphens
            return .string(str.lowercased()
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "_", with: "-")
                .filter { $0.isLetter || $0.isNumber || $0 == "-" })
        }

        // MARK: Base64 filters
        if filterName.equals("base64_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_decode")
            }
            let str = stringify(value, escape: false)
            guard let data = Data(base64Encoded: str) else { return .string(str) }
            return .string(String(data: data, encoding: .utf8) ?? str)
        }
        if filterName.equals("base64_encode") {
            let str = stringify(value)
            return .string(Data(str.utf8).base64EncodedString())
        }
        if filterName.equals("base64_url_safe_decode") {
            if value.isNull { return "" }
            guard value.isString else {
                throw RenderError.typeError(expected: "string", actual: "\(value.legacyTypeName)", operation: "base64_url_safe_decode")
            }
            var str = stringify(value, escape: false)
            // Convert URL-safe base64 to standard base64
            str = str.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            // Add padding if needed
            let remainder = str.count % 4
            if remainder > 0 {
                str += String(repeating: "=", count: 4 - remainder)
            }
            guard let data = Data(base64Encoded: str) else { return .string(stringify(value)) }
            return .string(String(data: data, encoding: .utf8) ?? stringify(value))
        }
        if filterName.equals("base64_url_safe_encode") {
            let str = stringify(value)
            return .string(Data(str.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_"))
        }

        // MARK: Array search filters (find, find_index, has, reject)
        if filterName.equals("find") {
            // String input: check substring containment
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                if args.count > 1 {
                    // Two-arg: find(key, value) — check if contains key AND key == value
                    let target = stringify(args[1])
                    if str.contains(search) && search == target { return .string(str) }
                } else {
                    if str.contains(search) { return .string(str) }
                }
                return .null
            }
            // Wrap dict input as single-element array
            let array: [RuntimeValue]
            if let arr = value.arrayValue { array = arr }
            else if isDictLike(value) { array = [value] }
            else { return .null }

            let property = args.first.stringValue
            let hasTarget = args.count > 1 && !(args[1].isNull)
            if let property {
                // Check for mixed arrays (has BOTH dict and non-dict items) — return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }

                if hasDicts {
                    // Array of hashes: property-based search
                    for item in array {
                        guard isDictLike(item) else { continue }
                        if hasTarget {
                            if areValuesEqual(dictValue(item, forKey: property), args[1]) { return item }
                        } else {
                            if let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) { return item }
                        }
                    }
                } else {
                    // Non-dict array: must be pure strings (no nil/bool/int mixed in)
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString { return .null }
                    // Array of strings: substring matching
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue {
                            if hasTarget {
                                if areValuesEqual(.string(str), args[1]) { return item }
                            } else {
                                if str.contains(property) { return item }
                            }
                        }
                    }
                }
            } else if hasTarget {
                let target = args[1]
                for item in array {
                    if areValuesEqual(item, target) { return item }
                }
            }
            return .null
        }
        if filterName.equals("find_index") {
            // String input: check substring containment — must come before array cast
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                if args.count > 1 {
                    let target = stringify(args[1])
                    if str.contains(search) && search == target { return .integer(Int64(0)) }
                } else {
                    if str.contains(search) { return .integer(Int64(0)) }
                }
                return .null
            }

            let array: [RuntimeValue]
            if let arr = value.arrayValue { array = arr }
            else if isDictLike(value) { array = [value] }
            else { return .null }

            let property = args.first.stringValue
            let hasTarget = args.count > 1 && !(args[1].isNull)
            if let property {
                // Check for mixed arrays — return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }

                if hasDicts {
                    for (index, item) in array.enumerated() {
                        guard isDictLike(item) else { continue }
                        if hasTarget {
                            if areValuesEqual(dictValue(item, forKey: property), args[1]) { return .integer(index.liquidInteger) }
                        } else {
                            if let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) { return .integer(index.liquidInteger) }
                        }
                    }
                } else {
                    // Non-dict array: must be pure strings (no nil/bool/int mixed in)
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString { return .null }
                    // String array: substring matching
                    for (index, item) in array.enumerated() {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue {
                            if hasTarget {
                                if areValuesEqual(.string(str), args[1]) { return .integer(index.liquidInteger) }
                            } else {
                                if str.contains(property) { return .integer(index.liquidInteger) }
                            }
                        }
                    }
                }
            } else if hasTarget {
                let target = args[1]
                for (index, item) in array.enumerated() {
                    if areValuesEqual(item, target) { return .integer(index.liquidInteger) }
                }
            }
            return .null
        }
        if filterName.equals("has") {
            // String input: check substring containment
            if let str = value.stringValue {
                let search = stringify(args.first ?? "")
                return .bool(str.contains(search))
            }
            // Hash input: check if key exists with matching value
            if isDictLike(value) {
                if let key = args.first.stringValue {
                    // Use truthiness check when second arg is nil/NSNull
                    let hasTarget = args.count >= 2 && !(args[1].isNull)
                    if hasTarget {
                        // Strict type comparison (no int-string coercion)
                        let dictVal = dictValue(value, forKey: key)
                        let target = args[1]
                        // Strict: Int vs String never equal
                        if (dictVal.isInteger && target.isString) || (dictVal.isString && target.isInteger) {
                            return false
                        }
                        return .bool(areValuesEqual(dictVal, target))
                    } else {
                        // has('key'): check if dict has truthy value for key
                        if let val = dictValue(value, forKey: key), !(val.isNull) { return .bool(isTruthy(val)) }
                        return false
                    }
                }
                return false
            }
            guard let array = value.arrayValue else { return false }

            if args.count >= 2, let property = args[0].stringValue {
                // has(key, value): check if any item[key] == value
                // Mixed arrays (has BOTH dict and non-dict items) → return nil
                let hasDicts = array.contains { isDictLike($0) }
                let hasNonDict = array.contains { !isDictLike($0) }
                if hasDicts && hasNonDict { return .null }
                let target = args[1]
                for item in array {
                    if isDictLike(item) {
                        if areValuesEqual(dictValue(item, forKey: property), target) { return true }
                    }
                }
                return false
            }

            if args.count == 1 {
                let arg = args[0]
                if let property = arg.stringValue {
                    // has('key'): check if any item has truthy value for key
                    let hasDicts = array.contains { isDictLike($0) }
                    let hasNonDict = array.contains { !isDictLike($0) }
                    if hasDicts && hasNonDict { return .null }
                    if hasDicts {
                        for item in array {
                            if isDictLike(item),
                               let val = dictValue(item, forKey: property), !(val.isNull), isTruthy(val) {
                                return true
                            }
                        }
                        return false
                    }
                    // Arrays with non-string/non-dict elements → return nil or throw
                    let hasNonStringNonDict = array.contains { !(systemPrimary($0).isString) && !isDictLike($0) && !(systemPrimary($0).isNull) }
                    if hasNonStringNonDict {
                        // Pure int arrays → throw; mixed arrays → return nil
                        let allInts = array.allSatisfy { systemPrimary($0).isInteger }
                        if allInts {
                            throw RenderError.typeError(expected: "string or hash", actual: "int array", operation: "has")
                        }
                        return .null
                    }
                    // String array: substring matching
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { continue }
                        if let str = systemPrimary(item).stringValue, str.contains(property) { return true }
                    }
                    return false
                } else {
                    // has(non-string): all-primitive arrays with string arg → throw
                    // For numeric arg, check value containment
                    for item in array {
                        if areValuesEqual(item, arg) { return true }
                    }
                    return false
                }
            }

            return false
        }
        if filterName.equals("reject") {
            if args.first.isNull {
                let items: [RuntimeValue]
                if let array = value.arrayValue { items = flattenArray(array) }
                else if value.isNull { items = [] }
                else { items = [value] }
                for item in items {
                    try budget.step()
                    if isDictLike(item) || (boxedStringContextEnabled && item.isHostString) || (hostOpaqueContextEnabled && item.isHostOpaque) { continue } // A missing key selects nil.
                    if systemPrimary(item).isString || systemPrimary(item).isInteger {
                        throw RenderError.custom("cannot select the property ''")
                    }
                    // Ruby stops the entire selection on the first value without
                    // a subscript method; later items are not inspected.
                    return .null
                }
                return .array(items)
            }
            // Hash input → return array of single-entry dicts (for nested for-loop iteration)
            if let pairs = orderedDictPairs(value) {
                let firstArg = args.first
                let property = firstArg.stringValue
                let targetArg: RuntimeValue? = args.count > 1 ? args[1] : nil
                let hasTarget = args.count > 1 && !(targetArg.isNull)

                if let property {
                    let propVal = dictValue(value, forKey: property)
                    let shouldReject: Bool
                    if hasTarget {
                        shouldReject = areValuesEqual(propVal, targetArg)
                    } else {
                        // reject: 'key' → reject if hash has truthy value for key
                        shouldReject = propVal != nil && !(propVal.isNull) && isTruthy(propVal!)
                    }
                    if shouldReject {
                        return RuntimeValue.array([])
                    }
                }
                // Not rejected — return array of single-entry OrderedDictionaries
                // so {% for itm in obj %} iterates each entry as a key-value pair
                return .array(pairs.map { (key, val) in
                    .object(RuntimeObject(uniqueKeysWithValues: [(key, val)]))
                })
            }
            // Wrap string input as single-element array, flatten nested arrays
            let array: [RuntimeValue]
            if let arr = value.arrayValue {
                array = flattenArray(arr)
            } else if let str = value.stringValue, !str.isEmpty {
                array = [.string(str)]
            } else {
                return RuntimeValue.array([])
            }
            let firstArg = args.first
            let property = firstArg.stringValue
            // Treat NSNull second arg as undefined → truthy check
            let targetArg: RuntimeValue? = args.count > 1 ? args[1] : nil
            let hasTarget = args.count > 1 && !(targetArg.isNull)

            if hostOpaqueContextEnabled, array.contains(where: { $0.isHostOpaque }),
               array.allSatisfy({ $0.isHostOpaque || (boxedStringContextEnabled && $0.isHostString) || isDictLike($0) || systemPrimary($0).isString }), let property {
                var retained: [RuntimeValue] = []
                for item in array {
                    try budget.step()
                    let value: RuntimeValue?
                    if item.isHostOpaque {
                        value = getObjectProperty(item, key: property)
                    } else if boxedStringContextEnabled && item.isHostString {
                        value = ScalarKey(property) == ScalarKey("to_liquid") ? item : nil
                    } else if isDictLike(item) {
                        value = dictValue(item, forKey: property)
                    } else if let string = systemPrimary(item).stringValue {
                        value = string.range(of: property, options: .literal) == nil ? nil : .string(property)
                    } else {
                        value = nil
                    }
                    let selected = hasTarget ? areValuesEqual(value, targetArg) : value.map { isTruthy($0) } ?? false
                    if !selected { retained.append(item) }
                }
                return .array(retained)
            }

            // For non-dict arrays
            if property == nil || !array.contains(where: { isDictLike($0) }) {
                // For string arrays, do substring matching
                if let searchStr = property {
                    // If array has non-string items (nil, bool, int), throw or return empty
                    let hasNonString = array.contains { !(boxedStringContextEnabled && $0.isHostString) && !(systemPrimary($0).isString) }
                    if hasNonString {
                        if array.contains(where: { systemPrimary($0).isInteger }) {
                            throw RenderError.typeError(expected: "string or hash", actual: "Int", operation: "reject")
                        }
                        return RuntimeValue.array([])
                    }
                    var result: [RuntimeValue] = []
                    for item in array {
                        if boxedStringContextEnabled && item.isHostString { result.append(item) }
                        else if let str = systemPrimary(item).stringValue {
                            if !str.contains(searchStr) { result.append(item) }
                        } else {
                            result.append(item)
                        }
                    }
                    return .array(result)
                }
                return .array(array)
            }

            guard let property else { return .array(array) }
            return .array(array.filter { item in
                guard isDictLike(item) else { return true }  // Keep non-dict items
                let propVal = dictValue(item, forKey: property)
                if hasTarget {
                    return !areValuesEqual(propVal, targetArg)
                } else {
                    // Keep items where property is falsy (nil, null, false, 0)
                    guard let val = propVal else { return true }  // missing key → keep
                    if val.isNull { return true }
                    return !isTruthy(val)
                }
            })
        }

        if filterName.equals("squish") {
            return .string(stringify(value).split(whereSeparator: { $0.isWhitespace }).joined(separator: " "))
        }
        if filterName.equals("remove_last") {
            let string = stringify(value)
            let target = args.first.map { stringify($0) } ?? ""
            guard !target.isEmpty, let range = string.range(of: target, options: [.backwards, .literal]) else { return .string(string) }
            var result = string; result.removeSubrange(range); return .string(result)
        }
        if !configuration.strictMode { return value }
        throw RenderError.undefinedFilter(filterName.string)
    }
}
