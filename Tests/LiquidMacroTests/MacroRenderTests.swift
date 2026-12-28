// SPDX-License-Identifier: Apache-2.0
//
// Public consumer tests: filters and tags written with the extension macros render
// exactly like hand-written ones (#112).
#if Macros
import Liquid
import LiquidMacros
import Testing

@LiquidExtension("test.shop")
enum Shop {
    /// Positional and named arguments with defaults.
    @LiquidFilter
    static func money(_ amount: Double, _ digits: Int64 = 2, currency: String = "EUR") -> String {
        let scale = (0..<digits).reduce(1.0) { result, _ in result * 10 }
        let rounded = (amount * scale).rounded() / scale
        return "\(rounded) \(currency)"
    }

    /// An explicit name, an optional argument and an optional result.
    @LiquidFilter("initial_of")
    static func initial(_ text: String, _ fallback: String? = nil) -> String? {
        text.first.map(String.init) ?? fallback
    }

    /// The context, async and throws.
    @LiquidFilter
    nonisolated(nonsending) static func lookup(_ key: String, context: LiquidFilterContext) async throws -> LiquidValue {
        try await context.value(at: ["data", key])
    }

    /// A required named argument and an array result.
    @LiquidFilter
    static func repeatText(_ text: String, times: Int64) -> [LiquidValue] {
        Array(repeating: .string(text), count: Int(max(0, times)))
    }

    /// An inline tag with arguments.
    @LiquidTag
    static func greet(_ who: String, punctuation: String = ".") -> String {
        "Hello, \(who)\(punctuation)"
    }

    /// A block tag with a Liquid body.
    @LiquidTag(body: .liquid)
    nonisolated(nonsending) static func shout(call: LiquidTagCall) async throws -> String {
        try await call.renderBody().uppercased()
    }

    /// A block tag with a raw body and the call.
    @LiquidTag("verbatim", body: .raw)
    static func keepRaw(call: LiquidTagCall) -> String {
        "[" + (call.rawBody ?? "") + "]"
    }
}

/// A global filter without an extension type.
@LiquidFilter
func shoutText(_ text: String) -> String { text.uppercased() }

private func render(_ source: String, context: LiquidObject = [:]) async throws -> String {
    let template = try LiquidTemplate(source, extensionProfile: try Shop.profile)
    return try await LiquidEngine().render(template, context: context)
}

@Suite("Extension macros")
struct MacroRenderTests {
    @Test("Generated filters map positional and named arguments")
    func filters() async throws {
        #expect(try await render("{{ 3.14159 | money }}") == "3.14 EUR")
        #expect(try await render("{{ 3.14159 | money: 1, currency: 'USD' }}") == "3.1 USD")
        #expect(try await render("{{ 'Ada' | initial_of }}|{{ '' | initial_of: '?' }}|{{ '' | initial_of }}") == "A|?|")
        #expect(try await render("{{ 'x' | lookup }}", context: ["data": ["x": "found"]]) == "found")
        #expect(try await render("{{ 'ab' | repeat_text: times: 3 | join: '-' }}") == "ab-ab-ab")
    }

    @Test("Generated tags render inline, Liquid and raw bodies")
    func tags() async throws {
        #expect(try await render("{% greet who, punctuation: '!' %}", context: ["who": "Ada"]) == "Hello, Ada!")
        #expect(try await render("{% shout %}hi {{ who }}{% endshout %}", context: ["who": "bo"]) == "HI BO")
        #expect(try await render("{% verbatim %}{{ x }}{% endverbatim %}") == "[{{ x }}]")
    }

    @Test("Wrong, missing and unknown arguments throw recoverable filter failures")
    func argumentFailures() async throws {
        let cases: [(String, String)] = [
            ("{{ 'text' | money }}", "input must be a number"),
            ("{{ 1 | money: 'two' }}", "argument 1 must be an integer"),
            ("{{ 1 | money: 1, 2 }}", "expected at most 1 positional argument, got 2"),
            ("{{ 1 | money: rate: 2 }}", "unknown named argument 'rate'"),
            ("{{ 'a' | repeat_text }}", "argument 'times' is missing; expected an integer"),
        ]
        for (source, message) in cases {
            let template = try LiquidTemplate(source, extensionProfile: try Shop.profile)
            let report = try await LiquidEngine().renderReport(template, options: .init(policy: .recover))
            #expect(report.diagnostics.contains { $0.message.contains(message) }, "\(source): \(report.diagnostics.map(\.message))")
        }
    }

    @Test("The generated members are ordinary public API values")
    func members() throws {
        #expect(Shop.filters.map(\.name) == ["money", "initial_of", "lookup", "repeat_text"])
        #expect(Shop.tags.map(\.name) == ["greet", "shout", "verbatim"])
        #expect(Shop.tags.map(\.markup) == [.arguments, .none, .none])
        #expect(Shop.tags.map(\.body) == [nil, .liquid, .raw])
        #expect(try Shop.profile.componentNames == ["test.shop"])
        #expect(shoutTextFilter.name == "shout_text")
    }

    @Test("Engine filters from a macro apply to every template")
    func engineFilters() async throws {
        let engine = try LiquidEngine(filters: [shoutTextFilter] + Shop.filters)
        #expect(try await engine.render(template: "{{ 'hi' | shout_text }} {{ 2 | money: 0 }}") == "HI 2.0 EUR")
    }
}
#endif
