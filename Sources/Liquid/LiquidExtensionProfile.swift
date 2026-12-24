// SPDX-License-Identifier: Apache-2.0

/// Explicit Liquid grammar extensions, independent of Shopify parser mode.
///
/// A profile is a set of named components. Each component may bring application
/// filters, and may replace standard filters by name (ADR 0004). A template is parsed
/// with one profile and carries it; the profile's filters apply only to templates
/// parsed with it. Combine components with ``combining(_:)``.
///
/// Profiles are values, not enum cases, so later releases can add profiles
/// without breaking code that compares or switches over them. Compare with
/// `==` or match a profile in a `switch` with a `default` branch. Equality compares
/// component names, because filter closures cannot be compared: one name must stand
/// for one meaning, and a changed meaning needs a new name.
public struct LiquidExtensionProfile: Sendable, Hashable, CustomStringConvertible {
    internal struct Component: Sendable {
        let name: String
        let filters: [ScalarKey: LiquidFilter]
        let replacedStandardFilters: Set<ScalarKey>
    }

    /// The profile's stable name: `standard`, one component's name, or the sorted
    /// component names joined by `+`.
    public let name: String
    internal let components: [Component]

    private init(builtIn name: String) {
        self.name = name
        self.components = name == "standard" ? [] : [Component(name: name, filters: [:], replacedStandardFilters: [])]
    }

    private init(components: [Component]) {
        self.components = components.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
        self.name = self.components.isEmpty ? "standard" : self.components.map(\.name).joined(separator: "+")
    }

    /// Creates a profile component with application filters.
    ///
    /// Filters in a profile apply only to templates parsed with a profile that contains
    /// this component, in addition to the engine's filters.
    /// - Parameters:
    ///   - name: Lowercase identifier segments separated by dots, such as `jekyll` or
    ///     `com.example.shop`; segments use `a-z`, digits, `_` and `-` and start with a
    ///     letter. `standard` and `closedSystemV1` are reserved.
    ///   - filters: Application filters of this component.
    ///   - replacingStandardFilters: Standard filter names that `filters` replace. Each
    ///     must be a standard name supplied in `filters`; only that spelling is replaced.
    /// - Throws: `LiquidError.invalidValue` for an invalid or reserved name, an invalid,
    ///   duplicate or unlisted standard filter name, or a listed name without a filter.
    public init(name: String, filters: [LiquidFilter] = [],
                replacingStandardFilters: Set<String> = []) throws {
        guard Self.admitsComponentName(name) else {
            throw LiquidError.invalidValue("Invalid extension profile name '\(name)'")
        }
        let validated = try LiquidFilter.validated(filters, replacingStandardFilters: replacingStandardFilters)
        self.init(components: [Component(name: name, filters: validated,
                                         replacedStandardFilters: Set(replacingStandardFilters.map(ScalarKey.init)))])
    }

    /// Open-source Shopify Liquid syntax, without components.
    public static let standard = LiquidExtensionProfile(builtIn: "standard")
    /// The closed, versioned resident-system property syntax.
    public static let closedSystemV1 = LiquidExtensionProfile(builtIn: "closedSystemV1")

    /// Combines profiles into one. The result contains every component of every profile.
    ///
    /// Combining is commutative, and `standard` is neutral. Nothing overrides silently.
    /// - Parameter profiles: Profiles to combine, in any order.
    /// - Returns: The combined profile.
    /// - Throws: `LiquidError.invalidValue` when two profiles contain the same component,
    ///   define the same filter name, or replace the same standard filter.
    public static func combining(_ profiles: [LiquidExtensionProfile]) throws -> LiquidExtensionProfile {
        var components: [Component] = []
        var names: Set<ScalarKey> = []
        var filterNames: [ScalarKey: String] = [:]
        for component in profiles.flatMap(\.components) {
            guard names.insert(ScalarKey(component.name)).inserted else {
                throw LiquidError.invalidValue("Extension profile component '\(component.name)' appears twice")
            }
            for key in component.filters.keys.sorted(by: { $0.string.utf8.lexicographicallyPrecedes($1.string.utf8) }) {
                if let other = filterNames[key] {
                    throw LiquidError.invalidValue(
                        "Filter '\(key.string)' is defined by both '\(other)' and '\(component.name)'")
                }
                filterNames[key] = component.name
            }
            components.append(component)
        }
        return LiquidExtensionProfile(components: components)
    }

    /// Whether this profile contains every component of another profile.
    /// Every profile contains `standard`.
    /// - Parameter other: The profile whose components are looked up.
    /// - Returns: True when each of its component names is part of this profile.
    public func contains(_ other: LiquidExtensionProfile) -> Bool {
        let own = Set(components.map { ScalarKey($0.name) })
        return other.components.allSatisfy { own.contains(ScalarKey($0.name)) }
    }

    /// The sorted component names; empty for `standard`.
    public var componentNames: [String] { components.map(\.name) }

    /// Application filter names this profile adds or replaces, in ascending UTF-8 order.
    public var filterNames: [String] {
        components.flatMap { $0.filters.keys.map(\.string) }.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// Standard filter names this profile replaces, in ascending UTF-8 order.
    public var replacedStandardFilters: [String] {
        components.flatMap { $0.replacedStandardFilters.map(\.string) }
            .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// The profile's stable name.
    public var description: String { name }

    /// Compares component names.
    /// - Parameters:
    ///   - lhs: A profile.
    ///   - rhs: Another profile.
    /// - Returns: Whether both have the same component names.
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name }

    /// Hashes the component names.
    /// - Parameter hasher: The hasher to feed.
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    internal var isClosedSystem: Bool { components.contains { $0.name == "closedSystemV1" } }
    internal var hasFilters: Bool { components.contains { !$0.filters.isEmpty } }

    internal var filters: [ScalarKey: LiquidFilter] {
        var result: [ScalarKey: LiquidFilter] = [:]
        for component in components { result.merge(component.filters) { first, _ in first } }
        return result
    }

    internal var replacedFilterKeys: Set<ScalarKey> {
        components.reduce(into: []) { $0.formUnion($1.replacedStandardFilters) }
    }

    private static func admitsComponentName(_ name: String) -> Bool {
        guard name != "standard", name != "closedSystemV1", !name.isEmpty, name.utf8.count <= 128 else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { segment in
            guard let first = segment.utf8.first, (97...122).contains(first) else { return false }
            return segment.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45 }
        }
    }
}

/// The closed system-property vocabulary for the first extension profile.
public enum LiquidSystemProperty: String, Sendable, CaseIterable {
    /// Ordinary recursive primary projection with all decorations removed.
    case value
    /// Admitted closed descriptor view.
    case descriptor
    /// Resident plain-text representation.
    case plain
    /// Resident HTML text-node representation.
    case htmlText
    /// Resident DIV-flow HTML representation.
    case html
}
