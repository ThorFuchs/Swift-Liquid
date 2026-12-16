// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

/// `LiquidExtensionProfile` is an extensible value type (ADR 0002): later profiles are
/// additions, and existing comparisons and `switch` statements keep compiling.
struct ExtensionProfileTests {
    @Test func profilesAreDistinctNamedValues() {
        #expect(LiquidExtensionProfile.standard != .closedSystemV1)
        #expect(LiquidExtensionProfile.standard.name == "standard")
        #expect(LiquidExtensionProfile.closedSystemV1.description == "closedSystemV1")
        #expect(Set([LiquidExtensionProfile.standard, .standard, .closedSystemV1]).count == 2)
    }

    @Test func profilesMatchInSwitchStatements() throws {
        func label(_ profile: LiquidExtensionProfile) -> String {
            switch profile {
            case .standard: "standard"
            case .closedSystemV1: "system"
            default: "other"
            }
        }
        #expect(label(try LiquidTemplate("x").extensionProfile) == "standard")
        #expect(label(try LiquidTemplate("x", extensionProfile: .closedSystemV1).extensionProfile) == "system")
    }
}
