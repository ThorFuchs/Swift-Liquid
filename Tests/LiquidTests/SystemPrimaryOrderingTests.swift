// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@_spi(LiquidTools) @testable import Liquid

private actor OrderingVisits {
    private var names: [String] = []
    func record(_ name: String) { names.append(name) }
    func snapshot() -> [String] { names }
}

@Suite("System-primary ordering")
struct SystemPrimaryOrderingTests {
    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func decoratedValuesOrderAsTheirPrimaries(mode: LiquidSyntaxMode) async throws {
        let one = try LiquidSystemDescriptor([.init("title", .text("first"))])
        let two = try LiquidSystemDescriptor([.init("title", .text("second"))])
        let textPolicy = try LiquidSystemPolicyIdentity(role: "content", bytes: [1], context: .htmlTextV1)
        let htmlPolicy = try LiquidSystemPolicyIdentity(role: "content", bytes: [2], context: .htmlFlowFragmentV1)
        let integer: LiquidSystemValue = .ordinary(.integer(9_007_199_254_740_993))
        let float: LiquidSystemValue = .ordinary(.number(9_007_199_254_740_992))
        let letter: LiquidSystemValue = .ordinary(.string("b"))
        func wrap(_ x: LiquidSystemValue) -> LiquidSystemValue { .decorated(.init(primary: x)) }
        let decoratedA: LiquidSystemValue = .decorated(.init(primary: integer, descriptor: one,
            plain: .qualified("first"), htmlText: .qualified("a", textPolicy), html: .qualified("<a>", htmlPolicy)))
        let decoratedB: LiquidSystemValue = .decorated(.init(primary: integer, descriptor: two,
            plain: .qualified("second"), htmlText: .qualified("b", textPolicy), html: .qualified("<b>", htmlPolicy)))
        let env = try LiquidSystemEnvironment([
            .init("i", integer), .init("di", decoratedA), .init("di2", decoratedB),
            .init("f", float), .init("df", wrap(float)),
            .init("s", letter), .init("ds", wrap(letter)), .init("a", .ordinary(.string("a"))),
            .init("bool", .ordinary(.bool(false))), .init("dbool", wrap(.ordinary(.bool(false)))),
            .init("nilv", .ordinary(.null)), .init("dnil", wrap(.ordinary(.null))),
            .init("arr", .array([.ordinary(.integer(1))])), .init("darr", wrap(.array([.ordinary(.integer(1))]))),
            .init("obj", .object([.init("k", .ordinary(.integer(1)))])), .init("dobj", wrap(.object([.init("k", .ordinary(.integer(1)))])))
        ])
        let engine = LiquidEngine(), registry = try LiquidTemplateRegistry([])
        let cases: [(String, String, String, String)] = [
            ("di", "f", "i", "f"), ("i", "df", "i", "f"), ("di", "df", "i", "f"),
            ("ds", "a", "s", "a"), ("di", "di2", "i", "i"),
            ("dbool", "i", "bool", "i"), ("dnil", "i", "nilv", "i"),
            ("darr", "i", "arr", "i"), ("dobj", "i", "obj", "i"),
            ("missing", "di", "missing", "i"),
        ]
        for (left, right, ordinaryLeft, ordinaryRight) in cases {
            for op in ["<", "<=", ">", ">="] {
                func render(_ a: String, _ b: String) async throws -> String {
                    let source = "{% if \(a) \(op) \(b) %}T{% else %}F{% endif %}"
                    return try await engine.render(LiquidTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1), environment: env, registry: registry)
                }
                let actual = try await render(left, right)
                let expected = try await render(ordinaryLeft, ordinaryRight)
                #expect(actual == expected, "\(left) \(op) \(right) in \(mode)")
            }
        }
        let representations = "{{ di.$descriptor.title }}|{{ di2.$descriptor.title }}|{{ di.$plain }}|{{ di2.$plain }}|{{ di.$htmlText }}|{{ di2.$htmlText }}|{{ di.$html }}|{{ di2.$html }}"
        let template = try LiquidTemplate(representations, syntaxMode: mode, extensionProfile: .closedSystemV1)
        #expect(try await engine.render(template, environment: env, registry: registry) == "first|second|first|second|a|b|<a>|<b>")
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func admittedHostWrappersUseTheirPrimary(mode: LiquidSyntaxMode) async throws {
        let hosts = [LiquidHostObject("number", numberValue: 3),
                     LiquidHostObject("node", node: LiquidHostNode(integerValue: 3)),
                     LiquidHostObject("string", stringValue: "b"),
                     LiquidHostObject("boolean", booleanValue: false),
                     LiquidHostObject("missingString", stringValue: nil)]
        let source = "{% if number > 2 %}T{% else %}F{% endif %}|{% if node > 2 %}T{% else %}F{% endif %}|{% if string > 'a' %}T{% else %}F{% endif %}|{% if boolean > 0 %}T{% else %}F{% endif %}|{% if missingString > 'a' %}T{% else %}F{% endif %}"
        let output = try await LiquidEngine().render(LiquidTemplate(source, syntaxMode: mode), hostObjects: hosts)
        #expect(output == "T|T|T|F|F")
    }

    @Test(arguments: [LiquidSyntaxMode.lax, .strict, .strict2])
    func onlyAuthorizedBranchInvokesCapability(mode: LiquidSyntaxMode) async throws {
        let visits = OrderingVisits()
        let filter = LiquidFilter("ordering_visit") { value, positional, _ in
            if case .string(let name) = positional[0] { await visits.record(name) }
            return value
        }
        let env = try LiquidSystemEnvironment([
            .init("di", .decorated(.init(primary: .ordinary(.integer(9_007_199_254_740_993))))),
            .init("f", .ordinary(.number(9_007_199_254_740_992)))
        ])
        let source = "{% if di > f %}{{ 'T' | ordering_visit: 'yes' }}{% else %}{{ 'F' | ordering_visit: 'no' }}{% endif %}"
        let root = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: .closedSystemV1)
        let output = try await LiquidEngine(filters: [filter]).render(root, environment: env, registry: LiquidTemplateRegistry([]))
        #expect(output == "T")
        #expect(await visits.snapshot() == ["yes"])
    }

    @Test func nonfiniteAdmissionAndInternalClassificationRemainBounded() throws {
        for d in [Double.infinity, -Double.infinity, Double.nan] {
            #expect(throws: LiquidSystemEnvironment.AdmissionError.invalidNumber) {
                try LiquidSystemEnvironment([.init("n", .decorated(.init(primary: .ordinary(.number(d)))))])
            }
        }
        let renderer = Renderer(systemContextEnabled: true)
        func wrapped(_ d: Double) -> RuntimeValue {
            .system(SystemRuntimeValue(primary: .nonFinite(RuntimeNonFinite(value: d)), descriptor: nil, plain: .notRequested, htmlText: .notRequested, html: .notRequested))
        }
        #expect(try renderer.isGreater(wrapped(.infinity), .integer(1)))
        #expect(try renderer.isLess(wrapped(-.infinity), .integer(1)))
        #expect(try !renderer.isLess(wrapped(.nan), .integer(1)))
    }
}
