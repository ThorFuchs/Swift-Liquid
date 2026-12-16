// SPDX-License-Identifier: Apache-2.0

/// Explicit Liquid grammar extensions, independent of Shopify parser mode.
///
/// Profiles are values, not enum cases, so later releases can add profiles
/// without breaking code that compares or switches over them. Compare with
/// `==` or match a profile in a `switch` with a `default` branch.
public struct LiquidExtensionProfile: Sendable, Hashable, CustomStringConvertible {
    /// The profile's stable name, such as `standard`.
    public let name: String

    private init(_ name: String) { self.name = name }

    /// Open-source Shopify Liquid syntax.
    public static let standard = LiquidExtensionProfile("standard")
    /// The closed, versioned resident-system property syntax.
    public static let closedSystemV1 = LiquidExtensionProfile("closedSystemV1")

    /// The profile's stable name.
    public var description: String { name }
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
