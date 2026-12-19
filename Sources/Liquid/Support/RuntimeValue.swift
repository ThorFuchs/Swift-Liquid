// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The renderer's invocation-local value. Every value the evaluator produces or
/// stores is one of these cases, so the hot path switches on a tag instead of
/// probing an existential with dynamic casts. Rare host and system forms are
/// stored indirectly to keep the common cases small.
internal enum RuntimeValue {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([RuntimeValue])
    /// A user or host object; preserves insertion order.
    case object(RuntimeObject)
    /// An engine record (forloop, tablerowloop, literal hashes): no implicit
    /// size command and sorted-key inspection.
    case record([String: RuntimeValue])
    case range(RuntimeRange)
    case special(LiquidSpecialValue)
    case safeHTML(SafeHTML)
    case nonFinite(RuntimeNonFinite)
    case runtimeSelf(RuntimeSelf)
    indirect case system(SystemRuntimeValue)
    indirect case hostObject(LiquidHostObject)
    case hostBoolean(RuntimeHostBoolean)
    case hostNumber(RuntimeHostNumber)
    indirect case hostString(RuntimeHostString)
    indirect case hostOpaque(RuntimeHostOpaque)
    indirect case hostNode(RuntimeHostNode)
    indirect case hostSequence(RuntimeHostSequence)
    /// Any other Swift value reached through reflection. It keeps the old
    /// untyped evaluator's fallbacks (description, truthiness) unchanged.
    indirect case foreign(Any)
}

extension RuntimeValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(integerLiteral value: Int64) { self = .integer(value) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(arrayLiteral elements: RuntimeValue...) { self = .array(elements) }
}

extension RuntimeValue {
    // MARK: Case accessors (the typed replacements for `as?` and `is`)

    @inline(__always) var isNull: Bool { if case .null = self { return true }; return false }
    @inline(__always) var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    @inline(__always) var int64Value: Int64? { if case .integer(let value) = self { return value }; return nil }
    @inline(__always) var doubleValue: Double? { if case .number(let value) = self { return value }; return nil }
    @inline(__always) var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    @inline(__always) var arrayValue: [RuntimeValue]? { if case .array(let value) = self { return value }; return nil }
    @inline(__always) var objectValue: RuntimeObject? { if case .object(let value) = self { return value }; return nil }
    @inline(__always) var recordValue: [String: RuntimeValue]? { if case .record(let value) = self { return value }; return nil }
    @inline(__always) var rangeValue: RuntimeRange? { if case .range(let value) = self { return value }; return nil }
    @inline(__always) var specialValue: LiquidSpecialValue? { if case .special(let value) = self { return value }; return nil }
    @inline(__always) var safeHTMLValue: SafeHTML? { if case .safeHTML(let value) = self { return value }; return nil }
    @inline(__always) var nonFiniteValue: RuntimeNonFinite? { if case .nonFinite(let value) = self { return value }; return nil }
    @inline(__always) var selfValue: RuntimeSelf? { if case .runtimeSelf(let value) = self { return value }; return nil }
    @inline(__always) var systemValue: SystemRuntimeValue? { if case .system(let value) = self { return value }; return nil }
    @inline(__always) var hostObjectValue: LiquidHostObject? { if case .hostObject(let value) = self { return value }; return nil }
    @inline(__always) var hostBooleanValue: RuntimeHostBoolean? { if case .hostBoolean(let value) = self { return value }; return nil }
    @inline(__always) var hostNumberValue: RuntimeHostNumber? { if case .hostNumber(let value) = self { return value }; return nil }
    @inline(__always) var hostStringValue: RuntimeHostString? { if case .hostString(let value) = self { return value }; return nil }
    @inline(__always) var hostOpaqueValue: RuntimeHostOpaque? { if case .hostOpaque(let value) = self { return value }; return nil }
    @inline(__always) var hostNodeValue: RuntimeHostNode? { if case .hostNode(let value) = self { return value }; return nil }
    @inline(__always) var hostSequenceValue: RuntimeHostSequence? { if case .hostSequence(let value) = self { return value }; return nil }

    @inline(__always) var isBool: Bool { boolValue != nil }
    @inline(__always) var isInteger: Bool { if case .integer = self { return true }; return false }
    @inline(__always) var isDouble: Bool { if case .number = self { return true }; return false }
    @inline(__always) var isString: Bool { if case .string = self { return true }; return false }
    @inline(__always) var isArray: Bool { if case .array = self { return true }; return false }
    @inline(__always) var isObject: Bool { if case .object = self { return true }; return false }
    @inline(__always) var isRecord: Bool { if case .record = self { return true }; return false }
    @inline(__always) var isRange: Bool { if case .range = self { return true }; return false }
    @inline(__always) var isSpecial: Bool { if case .special = self { return true }; return false }
    @inline(__always) var isSafeHTML: Bool { if case .safeHTML = self { return true }; return false }
    @inline(__always) var isNonFinite: Bool { if case .nonFinite = self { return true }; return false }
    @inline(__always) var isSelf: Bool { if case .runtimeSelf = self { return true }; return false }
    @inline(__always) var isSystem: Bool { if case .system = self { return true }; return false }
    @inline(__always) var isHostObject: Bool { if case .hostObject = self { return true }; return false }
    @inline(__always) var isHostBoolean: Bool { if case .hostBoolean = self { return true }; return false }
    @inline(__always) var isHostNumber: Bool { if case .hostNumber = self { return true }; return false }
    @inline(__always) var isHostString: Bool { if case .hostString = self { return true }; return false }
    @inline(__always) var isHostOpaque: Bool { if case .hostOpaque = self { return true }; return false }
    @inline(__always) var isHostNode: Bool { if case .hostNode = self { return true }; return false }
    @inline(__always) var isHostSequence: Bool { if case .hostSequence = self { return true }; return false }
    /// An ordered object or an engine record.
    @inline(__always) var isDictLike: Bool {
        switch self { case .object, .record: return true; default: return false }
    }
    /// Arrays, objects and records: the composite values with inspected output.
    @inline(__always) var isComposite: Bool {
        switch self { case .array, .object, .record: return true; default: return false }
    }

    // MARK: Untyped form (cold paths only)

    /// The value as the former untyped evaluator boxed it. Used only where its
    /// Swift type name, reflection or description is part of observable output
    /// (error messages, reflected properties, the final description fallback).
    var legacyBoxed: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .integer(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map(\.legacyBoxed)
        case .object(let object): return object
        case .record(let record): return record.mapValues(\.legacyBoxed)
        case .range(let value): return value
        case .special(let value): return value
        case .safeHTML(let value): return value
        case .nonFinite(let value): return value
        case .runtimeSelf(let value): return value
        case .system(let value): return value
        case .hostObject(let value): return value
        case .hostBoolean(let value): return value
        case .hostNumber(let value): return value
        case .hostString(let value): return value
        case .hostOpaque(let value): return value
        case .hostNode(let value): return value
        case .hostSequence(let value): return value
        case .foreign(let value): return value
        }
    }

    /// The Swift type name the untyped evaluator reported for this value.
    var legacyTypeName: String { "\(type(of: legacyBoxed))" }

    /// Wraps a value produced by reflection on a runtime payload.
    init(reflected value: Any) {
        switch value {
        case is NSNull: self = .null
        case let value as Bool: self = .bool(value)
        case let value as Int64: self = .integer(value)
        case let value as Double: self = .number(value)
        case let value as String: self = .string(value)
        case let value as RuntimeValue: self = value
        default: self = .foreign(value)
        }
    }

    /// The child of a runtime payload's reflection with this label, as the
    /// untyped evaluator found it through `Mirror`.
    func reflectedChild(_ label: String) -> RuntimeValue? {
        switch self {
        // Standard values reflect no labeled children.
        case .null, .bool, .integer, .number, .string, .array, .record, .special: return nil
        default: break
        }
        for child in Mirror(reflecting: legacyBoxed).children where child.label == label {
            return RuntimeValue(reflected: child.value)
        }
        return nil
    }
}

// Optional runtime values answer like a failed cast: `nil` is no case.
extension Optional where Wrapped == RuntimeValue {
    @inline(__always) var isNull: Bool { self?.isNull ?? false }
    @inline(__always) var boolValue: Bool? { self?.boolValue }
    @inline(__always) var int64Value: Int64? { self?.int64Value }
    @inline(__always) var doubleValue: Double? { self?.doubleValue }
    @inline(__always) var stringValue: String? { self?.stringValue }
    @inline(__always) var arrayValue: [RuntimeValue]? { self?.arrayValue }
    @inline(__always) var objectValue: RuntimeObject? { self?.objectValue }
    @inline(__always) var recordValue: [String: RuntimeValue]? { self?.recordValue }
    @inline(__always) var rangeValue: RuntimeRange? { self?.rangeValue }
    @inline(__always) var specialValue: LiquidSpecialValue? { self?.specialValue }
    @inline(__always) var safeHTMLValue: SafeHTML? { self?.safeHTMLValue }
    @inline(__always) var nonFiniteValue: RuntimeNonFinite? { self?.nonFiniteValue }
    @inline(__always) var selfValue: RuntimeSelf? { self?.selfValue }
    @inline(__always) var systemValue: SystemRuntimeValue? { self?.systemValue }
    @inline(__always) var hostObjectValue: LiquidHostObject? { self?.hostObjectValue }
    @inline(__always) var hostBooleanValue: RuntimeHostBoolean? { self?.hostBooleanValue }
    @inline(__always) var hostNumberValue: RuntimeHostNumber? { self?.hostNumberValue }
    @inline(__always) var hostStringValue: RuntimeHostString? { self?.hostStringValue }
    @inline(__always) var hostOpaqueValue: RuntimeHostOpaque? { self?.hostOpaqueValue }
    @inline(__always) var hostNodeValue: RuntimeHostNode? { self?.hostNodeValue }
    @inline(__always) var hostSequenceValue: RuntimeHostSequence? { self?.hostSequenceValue }
    @inline(__always) var isBool: Bool { self?.isBool ?? false }
    @inline(__always) var isInteger: Bool { self?.isInteger ?? false }
    @inline(__always) var isDouble: Bool { self?.isDouble ?? false }
    @inline(__always) var isString: Bool { self?.isString ?? false }
    @inline(__always) var isArray: Bool { self?.isArray ?? false }
    @inline(__always) var isObject: Bool { self?.isObject ?? false }
    @inline(__always) var isRecord: Bool { self?.isRecord ?? false }
    @inline(__always) var isRange: Bool { self?.isRange ?? false }
    @inline(__always) var isSpecial: Bool { self?.isSpecial ?? false }
    @inline(__always) var isSafeHTML: Bool { self?.isSafeHTML ?? false }
    @inline(__always) var isNonFinite: Bool { self?.isNonFinite ?? false }
    @inline(__always) var isSelf: Bool { self?.isSelf ?? false }
    @inline(__always) var isSystem: Bool { self?.isSystem ?? false }
    @inline(__always) var isHostObject: Bool { self?.isHostObject ?? false }
    @inline(__always) var isHostBoolean: Bool { self?.isHostBoolean ?? false }
    @inline(__always) var isHostNumber: Bool { self?.isHostNumber ?? false }
    @inline(__always) var isHostString: Bool { self?.isHostString ?? false }
    @inline(__always) var isHostOpaque: Bool { self?.isHostOpaque ?? false }
    @inline(__always) var isHostNode: Bool { self?.isHostNode ?? false }
    @inline(__always) var isHostSequence: Bool { self?.isHostSequence ?? false }
    @inline(__always) var isDictLike: Bool { self?.isDictLike ?? false }
    @inline(__always) var isComposite: Bool { self?.isComposite ?? false }
}

// Runtime values are invocation-owned (`RuntimeSelf` is a non-Sendable class,
// `foreign` holds any Swift value). Stating this explicitly also keeps the
// compiler from inferring Sendable through the recursive object case.
@available(*, unavailable) extension RuntimeValue: Sendable {}
@available(*, unavailable) extension RuntimeObject: Sendable {}
