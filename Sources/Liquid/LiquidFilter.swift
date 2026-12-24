// SPDX-License-Identifier: Apache-2.0

/// An application-defined filter supplied explicitly to an engine.
///
/// The callback receives admitted values and evaluated arguments. It may suspend;
/// its captures must be Sendable. Callbacks are trusted application code and may
/// run concurrently when the engine is shared across rendering tasks.
public struct LiquidFilter: Sendable {
    /// The exact, case-sensitive name used in a template's filter pipeline.
    public let name: String
    internal let resolve: @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidFilterResult
    /// How the result relates to its inputs when the filter itself declares nothing.
    internal let originBehavior: LiquidFilterOriginBehavior
    /// True when `resolve` declares an origin with each result.
    internal let declaresOrigins: Bool

    /// Creates a filter. Names and collisions are validated by the engine initializer.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - body: Input, positional arguments, and named arguments in source order.
    ///     Throw `LiquidFilterFailure` for an explicitly recoverable filter failure.
    public init(_ name: String,
                body: @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidValue) {
        self.init(name, origin: .unknown, body: body)
    }

    /// Creates a filter whose results relate to its input in a declared way.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - origin: How results relate to the input and arguments when output
    ///     origins are recorded.
    ///   - body: Input, positional arguments, and named arguments in source order.
    ///     Throw `LiquidFilterFailure` for an explicitly recoverable filter failure.
    public init(_ name: String, origin: LiquidFilterOriginBehavior,
                body: @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidValue) {
        self.name = name
        self.resolve = { LiquidFilterResult(try await body($0, $1, $2)) }
        self.originBehavior = origin
        self.declaresOrigins = false
    }

    /// Creates a filter that declares where each result came from, such as a
    /// lookup filter returning an entry of another input collection.
    /// - Parameters:
    ///   - name: One filter identifier; standard names and aliases are protected.
    ///   - body: Input, positional arguments, and named arguments in source
    ///     order; returns the value and its origin. Throw `LiquidFilterFailure`
    ///     for an explicitly recoverable filter failure.
    public static func resolving(_ name: String,
                                 body: @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidFilterResult) -> LiquidFilter {
        LiquidFilter(name: name, resolve: body)
    }

    private init(name: String, resolve: @escaping @Sendable (LiquidValue, [LiquidValue], LiquidObject) async throws -> LiquidFilterResult) {
        self.name = name
        self.resolve = resolve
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

/// An application filter failure that explicit diagnostic rendering may recover.
///
/// Other callback errors propagate unchanged. Cancellation, invalid values and
/// exhausted limits never become recovered filter failures.
public struct LiquidFilterFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// The explanation included in the rendering error or recovered diagnostic.
    public let message: String
    /// Creates an explicitly recoverable filter failure.
    /// - Parameter message: Explanation retained in the rendering error and recovered diagnostic.
    public init(_ message: String) { self.message = message }
    /// The filter's explanation.
    public var description: String { message }
}
