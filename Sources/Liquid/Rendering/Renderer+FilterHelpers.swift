// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+FilterHelpers.swift
//  LiquidRenderer
//
//

import Foundation

extension Renderer {
    // MARK: - Filter Helper Functions

    internal func truncateString(_ str: String, length: Int64, ending: String) -> String {
        let endingLength = ending.unicodeScalars.count.liquidInteger
        let truncateLength = length > endingLength ? length - endingLength : 0
        // Count scalars on UTF-8 lead bytes and stop one past the limit, so a
        // long input is not counted to its end. `end` is the start of scalar
        // number `truncateLength`, which is reached before the count passes
        // `length` because truncateLength <= max(length, 0).
        let utf8 = str.utf8
        var seen: Int64 = 0
        var end = utf8.startIndex
        var index = utf8.startIndex
        while index < utf8.endIndex {
            if utf8[index] & 0xC0 != 0x80 {
                if seen == truncateLength { end = index }
                seen += 1
                if seen > length { break }
            }
            index = utf8.index(after: index)
        }
        if seen <= length { return str }
        // Slice by scalar index and copy the bytes once; a String subscript
        // would round to a Character.
        return String(str.unicodeScalars[..<end]) + ending
    }

    internal func truncateWords(_ str: String, count: Int64, ending: String) -> String {
        // Ruby String#split(" ") recognizes ASCII whitespace, not every
        // Unicode whitespace scalar. ASCII bytes never occur inside a UTF-8
        // multi-byte sequence, so words can be cut on bytes.
        func isSeparator(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
        let utf8 = str.utf8
        var words: [Range<String.Index>] = []
        var index = utf8.startIndex
        while index < utf8.endIndex {
            while index < utf8.endIndex && isSeparator(utf8[index]) { index = utf8.index(after: index) }
            guard index < utf8.endIndex else { break }
            let start = index
            while index < utf8.endIndex && !isSeparator(utf8[index]) { index = utf8.index(after: index) }
            words.append(start..<index)
            // One word beyond the limit decides; the rest need no scan.
            if words.count.liquidInteger > count { break }
        }
        if words.count.liquidInteger <= count { return str }

        var result = ""
        for (offset, range) in words.prefix(Int(count)).enumerated() {
            if offset > 0 { result.append(" ") }
            result.append(contentsOf: String(utf8[range])!)
        }
        return result + ending
    }

    internal func stripHTML(_ str: String) -> String {
        var result = str
        // Shopify applies one case-sensitive block expression before removing tags.
        if let blocks = try? NSRegularExpression(pattern: "<script.*?</script>|<!--.*?-->|<style.*?</style>", options: .dotMatchesLineSeparators) {
            result = blocks.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count), withTemplate: "")
        }
        guard let regex = try? NSRegularExpression(pattern: "<.*?>", options: .dotMatchesLineSeparators) else {
            return result
        }
        return regex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count), withTemplate: "")
    }

    internal func slugify(_ str: String) -> String {
        var slug = str.lowercased()
        slug = slug.replacingOccurrences(of: " ", with: "-")

        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        slug = slug.unicodeScalars
            .filter { allowed.contains($0) }
            .map { String($0) }
            .joined()

        while slug.contains("--") {
            slug = slug.replacingOccurrences(of: "--", with: "-")
        }

        return slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    internal func compactArray(_ value: RuntimeValue, key: String? = nil) -> RuntimeValue {
        // Non-array: wrap as single-element array (Shopify behavior)
        let array: [RuntimeValue]
        if let arr = value.arrayValue { array = arr }
        else if value.isNull { return RuntimeValue.array([]) }
        else if let s = value.stringValue, s.isEmpty { return RuntimeValue.array([]) }
        else { array = [value] }

        if let key {
            // compact('key'): remove items where item[key] is nil
            return .array(array.filter { item in
                if boxedStringContextEnabled && item.isHostString { return false }
                if hostOpaqueContextEnabled && item.isHostOpaque { return getObjectProperty(item, key: key) != nil }
                guard isDictLike(item) else { return true }
                guard let val = dictValue(item, forKey: key) else { return false }
                return !(systemPrimary(val).isNull)
            })
        }

        return .array(array.compactMap { item -> RuntimeValue? in
            if boxedStringContextEnabled && item.isHostString { return item }
            if systemPrimary(item).isNull { return nil }
            return item
        })
    }

    internal func uniqueArray(_ value: RuntimeValue, key: String? = nil) throws -> RuntimeValue {
        guard let array = value.arrayValue else { return value }
        var seen = Set<RuntimeEqualityKey>()
        var unique: [RuntimeValue] = []
        let items = flattenArray(array)
        let hasBoxedStrings = boxedStringContextEnabled && items.contains { $0.isHostString }
        for item in items {
            try budget.step()
            let selected: RuntimeValue
            if let key, hasBoxedStrings {
                let primary = systemPrimary(item)
                if primary.isNull { return .null }
                if let string = primary.stringValue {
                    selected = string.range(of: key, options: .literal) == nil ? .null : .string(key)
                } else {
                    selected = dictValue(item, forKey: key) ?? .null
                }
            } else if hostOpaqueContextEnabled, item.isHostOpaque, let key {
                selected = getObjectProperty(item, key: key) ?? .null
            } else {
                selected = key.map { dictValue(item, forKey: $0) ?? .null } ?? item
            }
            guard let identity = RuntimeEqualityKey.make(selected) else { throw LiquidError.invalidValue("Unsupported value for uniq") }
            if seen.insert(identity).inserted { unique.append(item) }
        }
        return .array(unique)
    }

    internal func formatDate(_ value: RuntimeValue, format: String) throws -> RuntimeValue {
        guard !format.isEmpty else { return value }
        let date: LiquidDate
        if let integer = value.int64Value {
            date = try LiquidDate(seconds: integer)
        } else if let text = value.stringValue {
            if text.lowercased() == "now" || text.lowercased() == "today" {
                date = try LiquidDate.from(referenceTime)
            } else if !text.isEmpty && text.utf8.allSatisfy({ (48...57).contains($0) }) {
                guard let seconds = Int64(text) else { throw LiquidError.invalidValue("Date epoch is outside the supported range") }
                date = try LiquidDate(seconds: seconds)
            } else if let parsed = try parseLiquidDate(text.lowercased(), referenceTime: referenceTime) {
                date = parsed
            } else { return value }
        } else { return value }
        return try .string(renderStrftime(format, date: date, budget: budget))
    }

    internal func whereFilter(_ value: RuntimeValue, args: [RuntimeValue]) throws -> RuntimeValue {
        // where filter: filters an array to elements where a property equals a value
        // Usage: {{ products | where: 'available', true }}
        // Usage: {{ products | where: 'title' }}  (truthy check)
        let array: [RuntimeValue]
        if let items = value.arrayValue { array = items }
        else if isDictLike(value) || value.isString { array = [value] }
        else if value.isNull { return value }
        else { throw RenderError.typeError(expected: "array", actual: "\(value.legacyTypeName)", operation: "where") }
        guard args.count >= 1 else { return value }

        let property = stringify(args[0])
        // Ruby treats nil as an omitted target, but an empty string is a target.
        let targetArg: RuntimeValue? = args.count >= 2 ? args[1] : nil
        let hasTarget = targetArg != nil && !(targetArg.isNull)
        var selected: [RuntimeValue] = []
        for item in array {
            try Task.checkCancellation()
            let itemValue: RuntimeValue?
            if boxedStringContextEnabled && item.isHostString {
                itemValue = nil
            } else if let string = systemPrimary(item).stringValue {
                itemValue = property.isEmpty || string.range(of: property, options: .literal) != nil ? .string(property) : nil
            } else {
                itemValue = getObjectProperty(item, key: property)
            }
            if hasTarget {
                if areValuesEqual(itemValue, targetArg) { selected.append(item) }
            } else if let itemValue, !(itemValue.isNull), isTruthy(itemValue) {
                selected.append(item)
            }
        }
        return .array(selected)
    }

    internal func mapFilter(_ value: RuntimeValue, args: [RuntimeValue]) throws -> RuntimeValue {
        // map filter: extracts a property from each element in an array
        // Usage: {{ products | map: 'title' }}
        // Hash input: wrap as single-element array
        let array: [RuntimeValue]
        if let arr = value.arrayValue {
            // Flatten nested arrays (Shopify behavior)
            array = arr.flatMap { item -> [RuntimeValue] in
                if let nested = systemPrimary(item).arrayValue { return nested }
                return [item]
            }
        } else if isDictLike(value) || value.isSelf || value.isString {
            array = [value]
        } else if value.isNull {
            return RuntimeValue.array([])
        } else {
            throw RenderError.typeError(expected: "array", actual: "\(value.legacyTypeName)", operation: "map")
        }
        guard let property = args.first else { return value }

        let propertyName = stringify(property)
        // Each element must be a hash/object — Shopify throws for non-objects
        var result: [RuntimeValue] = []
        result.reserveCapacity(array.count)
        for item in array {
            if hostOpaqueContextEnabled && item.isHostOpaque {
                result.append(ScalarKey(propertyName) == ScalarKey("to_liquid") ? item : .null)
            } else if boxedStringContextEnabled && item.isHostString {
                result.append(propertyName == "to_liquid" ? item : .null)
            } else if let selfValue = item.selfValue {
                result.append(selfValue.lookup(propertyName) ?? .null)
            } else if isDictLike(item) {
                result.append(dictValue(item, forKey: propertyName) as RuntimeValue? ?? .null)
            } else if systemPrimary(item).isArray {
                // Empty arrays or nested arrays are not objects
                throw RenderError.typeError(expected: "hash", actual: "array", operation: "map")
            } else if systemPrimary(item).isNull {
                result.append(.null)
            } else if let string = systemPrimary(item).stringValue {
                result.append(string.range(of: propertyName, options: .literal) == nil ? .null : .string(propertyName))
            } else if systemPrimary(item).isInteger || systemPrimary(item).isDouble || systemPrimary(item).isBool {
                throw RenderError.typeError(expected: "hash", actual: "\(item.legacyTypeName)", operation: "map")
            } else {
                result.append(getObjectProperty(item, key: propertyName) ?? .null)
            }
        }
        return .array(result)
    }

    internal func getObjectProperty(_ object: RuntimeValue, key: String) -> RuntimeValue? {
        if hostOpaqueContextEnabled && object.isHostOpaque { return ScalarKey(key) == ScalarKey("to_liquid") ? object : nil }
        if boxedStringContextEnabled && object.isHostString { return nil }
        let object = systemPrimary(object)
        // Handle different object types
        if let val = dictValue(object, forKey: key) { return val }
        else if isDictLike(object) { return nil }
 else if let safeHTML = object.safeHTMLValue {
            return getObjectProperty(.string(safeHTML.value), key: key)
        }
        // For other types, use Mirror reflection
        return object.reflectedChild(key)
    }

    internal func areValuesEqual(_ a: RuntimeValue?, _ b: RuntimeValue?) -> Bool {
        let a = a.map { systemPrimary($0) }; let b = b.map { systemPrimary($0) }
        // Handle nil/NSNull — treat Swift nil and NSNull as equivalent
        let aIsNil = a == nil || a.isNull
        let bIsNil = b == nil || b.isNull
        if aIsNil && bIsNil { return true }
        if aIsNil || bIsNil { return false }

        // Unwrap the values
        let valueA = a!
        let valueB = b!
        if hostOpaqueContextEnabled {
            if let lhs = valueA.hostOpaqueValue, let rhs = valueB.hostOpaqueValue { return lhs.identity === rhs.identity }
            if valueA.isHostOpaque || valueB.isHostOpaque { return false }
        }

        // Compare based on types
        switch (valueA, valueB) {
        case (.string(let strA), .string(let strB)):
            return strA.utf8.elementsEqual(strB.utf8)
        case (.integer(let intA), .integer(let intB)):
            return intA == intB
        case (.number(let doubleA), .number(let doubleB)):
            return doubleA == doubleB
        case (.bool(let boolA), .bool(let boolB)):
            return boolA == boolB
        case (.null, .null):
            return true
        case (.foreign(let dateA as Date), .foreign(let dateB as Date)):
            return dateA == dateB
        default:
            // Try string comparison as fallback
            return stringify(valueA) == stringify(valueB)
        }
    }

    internal func sortFilter(_ value: RuntimeValue, args: [RuntimeValue]) throws -> RuntimeValue {
        // sort filter: sorts an array by a property or by the elements themselves
        // Usage: {{ products | sort }} or {{ products | sort: 'price' }}
        guard let array = value.arrayValue else { return value }

        // Resolve property name — treat nil/empty (undefined var) as no property
        let propertyName: String? = {
            guard let arg = args.first else { return nil }
            let s = stringify(arg)
            return s.isEmpty ? nil : s
        }()

        if let propertyName {
            // Each element's sort key is looked up once instead of once per
            // comparison; the stable sort sees the same keys in the same order.
            let keyed = array.map { (element: $0, key: getObjectProperty($0, key: propertyName)) }
            return .array(keyed.sorted { a, b in
                let aValue = a.key
                let bValue = b.key
                if aValue == nil && bValue == nil { return false }
                if aValue == nil { return false }
                if bValue == nil { return true }
                let left = aValue!, right = bValue!
                if let a = left.int64Value, let b = right.int64Value { return a < b }
                // Preserve exact native integers when the other key is a finite
                // native Double. Other property types retain their existing path.
                if left.isInteger, right.isDouble,
                   let a = left.int64Value, let b = right.doubleValue,
                   let order = compareInteger(a, toFiniteDouble: b) { return order < 0 }
                if left.isDouble, right.isInteger,
                   let a = left.doubleValue, let b = right.int64Value,
                   let order = compareInteger(b, toFiniteDouble: a) { return order > 0 }
                if (left.isInteger || left.isDouble), (right.isInteger || right.isDouble),
                   let a = numericValue(left), let b = numericValue(right) { return a < b }
                return stringify(left) < stringify(right)
            }.map(\.element))
        } else {
            var primitiveKinds = Set<Int>()
            var booleans = Set<Bool>()
            for item in array {
                if let boolean = item.boolValue { primitiveKinds.insert(2); booleans.insert(boolean) }
                else if item.isString { primitiveKinds.insert(1) }
                else if item.isInteger || item.isDouble { primitiveKinds.insert(0) }
            }
            if primitiveKinds.count > 1 || booleans.count > 1 {
                throw RenderError.custom("cannot sort values of incompatible types")
            }
            // Check for incompatible mixed complex/primitive types
            let hasComplex = array.contains { isDictLike($0) || systemPrimary($0).isArray }
            let hasPrimitive = array.contains { let v = systemPrimary($0); return v.isString || v.isInteger || v.isDouble || v.isBool }
            if hasComplex && hasPrimitive {
                throw RenderError.typeError(expected: "homogeneous array", actual: "mixed complex/primitive types", operation: "sort")
            }
            return .array(array.sorted { compareForSort($0, $1) })
        }
    }

    internal func sortNaturalFilter(_ value: RuntimeValue, args: [RuntimeValue]) throws -> RuntimeValue {
        // sort_natural: case-insensitive sort, items without key go to end
        guard let array = value.arrayValue else { return value }

        let propertyName: String? = {
            guard let arg = args.first else { return nil }
            let s = stringify(arg)
            return s.isEmpty ? nil : s
        }()

        if let propertyName {
            return try .array(array.sorted { a, b in
                try compareForSortNatural(getObjectProperty(a, key: propertyName) ?? .null,
                                          getObjectProperty(b, key: propertyName) ?? .null)
            })
        } else {
            return try .array(array.sorted { try compareForSortNatural($0, $1) })
        }
    }

    internal func sumValues(_ value: RuntimeValue, property: String? = nil) throws -> RuntimeValue {
        guard let array = value.arrayValue else {
            if let integer = value.int64Value { return .integer(integer) }
            guard let number = numericValue(value) else { return .integer(Int64(0)) }
            if let string = value.stringValue {
                if let integer = Int64(string) { return .integer(integer) }
                if !string.contains(".") || Double(string) == nil { return try .integer(checkedInteger(number)) }
            }
            return .number(number)
        }
        var result: RuntimeValue = .integer(0)
        // Ruby Liquid converts Float inputs to decimal before summing and only
        // converts back to Float once at the end. Keep the existing arithmetic
        // path as a fallback when Foundation cannot represent an exact sum.
        var decimalResult = Decimal.zero
        var decimalExact = true
        var hasFloat = false
        for item in flattenArray(array) {
            try budget.step()
            let target: RuntimeValue
            if let property {
                guard isDictLike(item) else { throw RenderError.typeError(expected: "hash", actual: "value", operation: "sum") }
                target = dictValue(item, forKey: property) ?? .integer(Int64(0))
            } else { target = item }
            let primary = systemPrimary(target)
            let number: RuntimeValue?
            if primary.isInteger || primary.isDouble { number = primary }
            else if let text = primary.stringValue {
                if let integer = Int64(text) { number = .integer(integer) }
                else { number = Double(text).map(RuntimeValue.number) }
            } else { number = nil }
            guard let number else { continue }
            result = try add(result, number)
            if number.isDouble { hasFloat = true }
            if decimalExact {
                let text: String
                if let integer = number.int64Value { text = String(integer) }
                else if let floating = number.doubleValue, floating.isFinite { text = String(floating) }
                else { decimalExact = false; continue }
                if var operand = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) {
                    if let floating = number.doubleValue,
                       Double(NSDecimalNumber(decimal: operand).stringValue) != floating {
                        decimalExact = false
                        continue
                    }
                    var previous = decimalResult
                    var next = Decimal.zero
                    if NSDecimalAdd(&next, &previous, &operand, .plain) == .noError {
                        decimalResult = next
                    } else { decimalExact = false }
                } else { decimalExact = false }
            }
        }
        if hasFloat && decimalExact, let value = Double(NSDecimalNumber(decimal: decimalResult).stringValue), value.isFinite {
            return .number(value)
        }
        return result
    }

    internal func jsonEncode(_ value: RuntimeValue) throws -> RuntimeValue {
        // Handle scalar types that need special JSON encoding
        switch value {
        case .string(let str):
            // Strings need to be quoted to be valid JSON
            let escaped = str
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\t", with: "\\t")
                .replacingOccurrences(of: "/", with: "\\/")
            return .safeHTML(SafeHTML("\"\(escaped)\""))
        case .bool(let bool):
            return .safeHTML(SafeHTML(bool ? "true" : "false"))
        case .integer(let int):
            return .safeHTML(SafeHTML(String(int)))
        case .number(let double):
            return .safeHTML(SafeHTML(String(double)))
        case .null:
            return .safeHTML(SafeHTML("null"))
        case .safeHTML(let safeHTML):
            // SafeHTML wraps a string value - extract it and treat as string
            let stringValue = String(describing: safeHTML.value)
            let escaped = stringValue
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\t", with: "\\t")
                .replacingOccurrences(of: "/", with: "\\/")
            return .safeHTML(SafeHTML("\"\(escaped)\""))
        case .foreign(let date as Date):
            // Encode date as ISO8601 string
            let dateStr = ISO8601DateFormatter().string(from: date)
            return .safeHTML(SafeHTML("\"\(dateStr)\""))
        default:
            // For arrays and objects, use JSONSerialization
            let jsonValue = convertToJSONCompatible(value)
            let data = try JSONSerialization.data(withJSONObject: jsonValue, options: [.sortedKeys])
            guard let jsonString = String(data: data, encoding: .utf8) else {
                throw RenderError.filterError("json", underlying: "Failed to encode value as JSON")
            }
            return .safeHTML(SafeHTML(jsonString))
        }
    }

    internal func convertToJSONCompatible(_ value: RuntimeValue) -> RuntimeValue {
        switch value {
        case .array(let array):
            return .array(array.map { convertToJSONCompatible($0) })
        case .record(let dict):
            return .record(dict.mapValues { convertToJSONCompatible($0) })
        case .object(let ordered):
            var result: [String: RuntimeValue] = [:]
            for (key, val) in ordered {
                result[key] = convertToJSONCompatible(val)
            }
            return .record(result)
        case .safeHTML(let safeHTML):
            return .string(safeHTML.value)
        case .null:
            return .null
        case .foreign(let date as Date):
            return .string(ISO8601DateFormatter().string(from: date))
        case .bool(let bool):
            return .bool(bool)
        case .number(let num):
            return .number(num)
        case .integer(let num):
            return .integer(num)
        case .string(let str):
            return .string(str)
        default:
            return .string(String(describing: value.legacyBoxed))
        }
    }


}
