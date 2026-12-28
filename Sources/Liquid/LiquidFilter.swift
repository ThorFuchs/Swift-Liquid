// SPDX-License-Identifier: Apache-2.0
import JSON

/// An application-defined filter supplied explicitly to an engine.
///
/// The callback receives admitted values and evaluated arguments. It may suspend;
/// its captures must be Sendable. Callbacks are trusted application code and may
/// run concurrently when the engine is shared across rendering tasks.
public struct LiquidFilter: Sendable {
    /// The exact, case-sensitive name used in a template's filter pipeline.
    public let name: String
    /// The callback; the context is nil unless `usesContext` is true.
    internal let resolve: nonisolated(nonsending) @Sendable (LiquidValue, [LiquidValue], LiquidObject, LiquidFilterContext?) async throws -> LiquidFilterResult
    /// True for filters created with a context callback; only they get one.
    internal let usesContext: Bool
    /// How the result relates to its inputs when the filter itself declares nothing.
    internal let originBehavior: LiquidFilterOriginBehavior
    /// True when `resolve` declares an origin with each result.
    internal let declaresOrigins: Bool

    /// Creates a filter. Names and collisions are validated by the engine initializer.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - body: Input, positional arguments, and named arguments in source order.
    ///     Throw `LiquidCallbackFailure` for an explicitly recoverable filter failure.
    public init(_ name: String,
                body: nonisolated(nonsending) @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidValue) {
        self.init(name, origin: .unknown, body: body)
    }

    /// Creates a filter whose results relate to its input in a declared way.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - origin: How results relate to the input and arguments when output
    ///     origins are recorded.
    ///   - body: Input, positional arguments, and named arguments in source order.
    ///     Throw `LiquidCallbackFailure` for an explicitly recoverable filter failure.
    public init(_ name: String, origin: LiquidFilterOriginBehavior,
                body: nonisolated(nonsending) @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidValue) {
        self.name = name
        self.resolve = { input, positional, named, _ in LiquidFilterResult(try await body(input, positional, named)) }
        self.usesContext = false
        self.originBehavior = origin
        self.declaresOrigins = false
    }

    /// Creates a filter that receives typed arguments and the render context,
    /// for filters that read the template scope, the current template name or
    /// Liquid expressions given as strings (such as Jekyll's `where_exp`).
    ///
    /// The context is valid only during the call and is not `Sendable`.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - origin: How results relate to the input and arguments when output
    ///     origins are recorded.
    ///   - body: Input, typed arguments and the context of this call.
    ///     Throw `LiquidCallbackFailure` for an explicitly recoverable filter failure.
    public init(contextual name: String, origin: LiquidFilterOriginBehavior = .unknown,
                body: nonisolated(nonsending) @escaping @Sendable (LiquidValue, LiquidFilterArguments, LiquidFilterContext) async throws -> LiquidValue) {
        self.name = name
        self.resolve = { input, positional, named, context in
            guard let context else { throw LiquidError.rendering("Internal error: filter context missing") }
            return LiquidFilterResult(try await body(input, LiquidFilterArguments(positional, named: named), context))
        }
        self.usesContext = true
        self.originBehavior = origin
        self.declaresOrigins = false
    }

    /// Creates a filter that declares where each result came from, such as a
    /// lookup filter returning an entry of another input collection.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - body: Input, positional arguments, and named arguments in source
    ///     order; returns the value and its origin. Throw `LiquidCallbackFailure`
    ///     for an explicitly recoverable filter failure.
    public static func resolving(_ name: String,
                                 body: nonisolated(nonsending) @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidFilterResult) -> LiquidFilter {
        LiquidFilter(name: name, usesContext: false) { input, positional, named, _ in try await body(input, positional, named) }
    }

    /// Creates a filter that receives typed arguments and the render context and
    /// declares where each result came from.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - body: Input, typed arguments and the context of this call; returns
    ///     the value and its origin. Throw `LiquidCallbackFailure` for an
    ///     explicitly recoverable filter failure.
    public static func resolving(contextual name: String,
                                 body: nonisolated(nonsending) @escaping @Sendable (LiquidValue, LiquidFilterArguments, LiquidFilterContext) async throws -> LiquidFilterResult) -> LiquidFilter {
        LiquidFilter(name: name, usesContext: true) { input, positional, named, context in
            guard let context else { throw LiquidError.rendering("Internal error: filter context missing") }
            return try await body(input, LiquidFilterArguments(positional, named: named), context)
        }
    }

    private init(name: String, usesContext: Bool,
                 resolve: nonisolated(nonsending) @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject, LiquidFilterContext?) async throws -> LiquidFilterResult) {
        self.name = name
        self.resolve = resolve
        self.usesContext = usesContext
        self.originBehavior = .unknown
        self.declaresOrigins = true
    }

    internal static func validated(_ filters: [LiquidFilter],
                                   replacingStandardFilters replaced: Set<String> = []) throws -> [ScalarKey: LiquidFilter] {
        for name in replaced.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            guard standardFilterNames.contains(name) else {
                throw LiquidError.invalidValue("'\(name)' is not a standard filter and cannot be replaced")
            }
            guard filters.contains(where: { $0.name == name }) else {
                throw LiquidError.invalidValue("Replaced standard filter '\(name)' has no replacement filter")
            }
        }
        var result: [ScalarKey: LiquidFilter] = [:]
        for filter in filters {
            let name = filter.name
            guard SOFilterNameGrammar.admitsCompleteName(name) else {
                throw LiquidError.invalidValue("Invalid custom filter name '\(name)'")
            }
            guard !standardFilterNames.contains(name) || replaced.contains(name) else {
                throw LiquidError.invalidValue("Custom filter '\(name)' conflicts with a standard filter or alias")
            }
            let key = ScalarKey(name)
            guard result[key] == nil else {
                throw LiquidError.invalidValue("Duplicate custom filter '\(name)'")
            }
            result[key] = filter
        }
        return result
    }
}

/// A failure a filter, tag or host callback reports on purpose (#99).
///
/// Throwing it opts into the explicit diagnostic: the raising API throws a runtime
/// ``LiquidError`` with this message, and diagnostic rendering recovers it. Any other
/// error a callback throws propagates unchanged. Cancellation, invalid values and
/// exhausted limits never become recovered callback failures.
public struct LiquidCallbackFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// The explanation included in the rendering error or recovered diagnostic.
    public let message: String
    /// Creates an explicitly recoverable callback failure.
    /// - Parameter message: Explanation retained in the rendering error and recovered diagnostic.
    public init(_ message: String) { self.message = message }
    /// The callback's explanation.
    public var description: String { message }
}

/// The former filter failure, now ``LiquidCallbackFailure``.
@available(*, deprecated, renamed: "LiquidCallbackFailure", message: "5.0 uses one callback failure for filters, tags and hosts")
public typealias LiquidFilterFailure = LiquidCallbackFailure

extension LiquidFilter {
    /// An opt-in filter that writes its input as JSON, for consumers that would otherwise
    /// each define their own (such as Jekyll's `jsonify` or a `to_json`).
    ///
    /// Objects keep their key order; integers and decimals follow the ADR-0003 number
    /// rule. The filter takes no arguments. Register it under the name templates use.
    /// - Parameters:
    ///   - name: The filter name, `json` by default. `json` is not a standard filter.
    ///   - indentation: Spaces per nesting level, 0 through 8; nil writes compact JSON.
    /// - Returns: The filter.
    public static func json(named name: String = "json", indentation: Int? = nil) -> LiquidFilter {
        LiquidFilter(name, origin: .derivedFromArguments) { input, positional, named in
            try LiquidFilterArguments(positional, named: named).rejectExtraPositional(beyond: 0)
            try LiquidFilterArguments(positional, named: named).rejectUnknownNamed([])
            let json: JSON
            do { json = try JSON(input) } catch { throw LiquidCallbackFailure("cannot write the value as JSON: \(error)") }
            let writer = JSONWriter(options: .init(indentation: indentation, keyOrder: .insertion, numberStyle: .preserved))
            return .string(try writer.writeString(json))
        }
    }
}
