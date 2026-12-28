// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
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

/// Public, composable profiles and explicit replacement of standard filters (ADR 0004).
@Suite("Composable extension profiles")
struct ComposableExtensionProfileTests {
    private static let shout = LiquidFilter("shout") { input, _, _ in .string((input.stringValue ?? "").uppercased() + "!") }
    private static let whisper = LiquidFilter("whisper") { input, _, _ in .string((input.stringValue ?? "").lowercased()) }

    @Test("Component names are validated and reserved names are rejected")
    func names() throws {
        for name in ["jekyll", "com.example.shop", "layouts_v2", "a-b.c1"] {
            #expect(try LiquidExtensionProfile(name: name).name == name)
        }
        for name in ["", "standard", "closedSystemV1", "Jekyll", "1abc", "a..b", ".a", "a+b", "a b"] {
            #expect(throws: LiquidError.self) { try LiquidExtensionProfile(name: name) }
        }
    }

    @Test("Combining is commutative, standard is neutral and collisions fail")
    func combining() throws {
        let a = try LiquidExtensionProfile(name: "b.loud", filters: [Self.shout])
        let b = try LiquidExtensionProfile(name: "a.quiet", filters: [Self.whisper])
        let ab = try LiquidExtensionProfile.combining([a, b])
        let ba = try LiquidExtensionProfile.combining([b, .standard, a])
        #expect(ab == ba)
        #expect(ab.name == "a.quiet+b.loud")
        #expect(ab.componentNames == ["a.quiet", "b.loud"])
        #expect(ab.filterNames == ["shout", "whisper"])
        #expect(try LiquidExtensionProfile.combining([.standard]) == .standard)
        #expect(try LiquidExtensionProfile.combining([a]) == a)
        #expect(ab.contains(a) && ab.contains(b) && ab.contains(.standard) && !a.contains(b))
        #expect(throws: LiquidError.self) { try LiquidExtensionProfile.combining([a, a]) }
        let otherShout = try LiquidExtensionProfile(name: "c.loud", filters: [Self.shout])
        #expect(throws: LiquidError.self) { try LiquidExtensionProfile.combining([a, otherShout]) }
        let system = try LiquidExtensionProfile.combining([.closedSystemV1, a])
        #expect(system.contains(.closedSystemV1) && system != .closedSystemV1)
    }

    @Test("Profile filters apply only to templates parsed with the profile")
    func profileFiltersAreTemplateScoped() async throws {
        let profile = try LiquidExtensionProfile(name: "loud", filters: [Self.shout])
        let engine = LiquidEngine(strictFilters: true)
        let loud = try LiquidTemplate("{{ 'hi' | shout }}", extensionProfile: profile)
        #expect(try await engine.render(loud) == "HI!")
        let plain = try LiquidTemplate("{{ 'hi' | shout }}")
        await #expect(throws: LiquidError.self) { try await engine.render(plain) }
        let partial = try LiquidTemplate("{{ x | shout }}", extensionProfile: profile)
        let root = try LiquidTemplate("{% render 'p', x: 'a' %}", extensionProfile: profile)
        #expect(try await engine.render(root, templates: ["p": partial]) == "A!")
        let sourced = try await engine.render(root, partialSources: ["p": "{{ x | shout }}"])
        #expect(sourced == "A!")
    }

    @Test("Engine and profile filters with the same name fail; differing partial profiles fail")
    func renderStartCollisions() async throws {
        let profile = try LiquidExtensionProfile(name: "loud", filters: [Self.shout])
        let engine = try LiquidEngine(filters: [Self.shout])
        await #expect(throws: LiquidError.self) {
            try await engine.render(try LiquidTemplate("x", extensionProfile: profile))
        }
        let root = try LiquidTemplate("{% render 'p' %}", extensionProfile: profile)
        await #expect(throws: LiquidError.self) {
            try await LiquidEngine().render(root, templates: ["p": try LiquidTemplate("p")])
        }
    }

    @Test("Standard filters are replaced only by name, never by accident")
    func replacementValidation() throws {
        let sort = LiquidFilter("sort") { input, _, _ in input }
        #expect(throws: LiquidError.self) { try LiquidEngine(filters: [sort]) }
        #expect(throws: LiquidError.self) { try LiquidEngine(filters: [sort], replacingStandardFilters: ["shout"]) }
        #expect(throws: LiquidError.self) { try LiquidEngine(filters: [Self.shout], replacingStandardFilters: ["sort"]) }
        #expect(throws: LiquidError.self) { try LiquidExtensionProfile(name: "x", filters: [sort]) }
        let engine = try LiquidEngine(filters: [sort], replacingStandardFilters: ["sort"])
        #expect(engine.replacedStandardFilters == ["sort"])
        let profile = try LiquidExtensionProfile(name: "x", filters: [sort], replacingStandardFilters: ["sort"])
        #expect(profile.replacedStandardFilters == ["sort"])
        let other = try LiquidExtensionProfile(name: "y", filters: [sort], replacingStandardFilters: ["sort"])
        #expect(throws: LiquidError.self) { try LiquidExtensionProfile.combining([profile, other]) }
    }

    @Test("A replaced standard filter runs the application filter; aliases stay standard")
    func replacementRendering() async throws {
        let reverseWords = LiquidFilter("sort") { input, _, _ in
            .array((input.arrayValue ?? []).reversed())
        }
        let marker = LiquidFilter("escape") { input, _, _ in .string("<escaped:\(input.stringValue ?? "")>") }
        let engine = try LiquidEngine(filters: [reverseWords, marker], replacingStandardFilters: ["sort", "escape"])
        #expect(try await engine.render(template: "{{ list | sort | join: ',' }}", context: ["list": ["b", "c", "a"]]) == "a,c,b")
        #expect(try await engine.render(template: "{{ '<' | escape }}|{{ '<' | h }}") == "<escaped:<>|&lt;")
        #expect(try await LiquidEngine().render(template: "{{ list | sort | join: ',' }}", context: ["list": ["b", "c", "a"]]) == "a,b,c")
        let profile = try LiquidExtensionProfile(name: "rev", filters: [reverseWords], replacingStandardFilters: ["sort"])
        let template = try LiquidTemplate("{{ list | sort | join: ',' }}", extensionProfile: profile)
        #expect(try await LiquidEngine().render(template, context: ["list": [1, 2, 3]]) == "3,2,1")
        let recovering = LiquidFilter("sort") { _, _, _ in throw LiquidCallbackFailure("no sorting today") }
        let failing = try LiquidEngine(filters: [recovering], replacingStandardFilters: ["sort"])
        let result = try await failing.renderWithDiagnostics(template: "[{{ list | sort }}]", context: ["list": [1]])
        #expect(result.diagnostics.first?.message.contains("no sorting today") == true)
    }
}
