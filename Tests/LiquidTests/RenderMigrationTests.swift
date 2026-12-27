// SPDX-License-Identifier: Apache-2.0
@_spi(LiquidTools) import Liquid
import Testing

/// Each deprecated 4.0 overload (#90) names the `renderReport` options that replace it.
/// These tests follow the deprecation messages and check that the replacement renders
/// the same output, diagnostics and metrics counts.
@Suite("Deprecated render overloads and their renderReport replacements")
struct RenderMigrationTests {
    private let engine = LiquidEngine()
    private let context: LiquidObject = ["items": ["x", "y"], "name": "Ada"]

    @Test("Diagnostics, metrics and both map to policy and collectMetrics")
    @available(*, deprecated, message: "Exercises the deprecated overloads")
    func diagnosticsAndMetrics() async throws {
        let template = try LiquidTemplate("{{ name }}{% assign b = items | reject: missing %}{{ items | join: ',' }}")
        let partials = ["p": try LiquidTemplate("[{{ name }}]")]

        let old = try await engine.renderWithDiagnostics(template, context: context, templates: partials)
        let new = try await engine.renderReport(template, context: context,
                                                options: .init(composition: .parsed(partials), policy: .recover))
        #expect(old.output == new.output)
        #expect(old.diagnostics.map(\.message) == new.diagnostics.map(\.message))
        #expect(!new.diagnostics.isEmpty)

        let clean = try LiquidTemplate("{% for i in items %}{{ i }}{% render 'p', name: name %}{% endfor %}")
        let measured = try await engine.renderWithMetrics(clean, context: context, templates: partials)
        let report = try await engine.renderReport(clean, context: context,
                                                   options: .init(composition: .parsed(partials), collectMetrics: true))
        #expect(measured.output == report.output)
        #expect(measured.metrics.outputBytes == report.metrics?.outputBytes)
        #expect(measured.metrics.loopIterations == report.metrics?.loopIterations)

        let both = try await engine.renderWithDiagnosticsAndMetrics(template, context: context, templates: partials)
        let combined = try await engine.renderReport(template, context: context, options:
            .init(composition: .parsed(partials), policy: .recover, collectMetrics: true))
        #expect(both.output == combined.output)
        #expect(both.diagnostics.count == combined.diagnostics.count)
        #expect(both.metrics.renderSteps == combined.metrics?.renderSteps)
    }

    @Test("Host objects, source partials with a resolver and exact registries")
    @available(*, deprecated, message: "Exercises the deprecated overloads")
    func compositions() async throws {
        let product = LiquidHostObject("product", properties: [LiquidHostProperty("title") { "Guide" }])
        let page = try LiquidTemplate("{{ product.title }}|{% render 'card' %}")
        let sources = ["cards/card": "card:{{ name }}"]
        let resolver = LiquidTemplateNameResolver(select: { "cards/" + $0 }, missing: { "no \($0)" })

        #expect(try await engine.render(page, context: context, hostObjects: [product],
                                        templates: ["card": try LiquidTemplate("card")])
            == (try await engine.renderReport(page, context: context, options:
                .init(composition: .parsed(["card": try LiquidTemplate("card")]), hostObjects: [product]))).output)
        #expect(try await engine.render(page, context: context, partialSources: sources, resolver: resolver)
            == (try await engine.renderReport(page, context: context, options:
                .init(composition: .lazySources(sources, resolver: resolver)))).output)

        let registry = try LiquidTemplateRegistry([.init("card", .raw("card:{{ name }}"))])
        let root = "{% render 'card' %}"
        #expect(try await engine.render(template: root, context: context, registry: registry)
            == (try await engine.renderReport(try LiquidTemplate(root), context: context, options:
                .init(composition: .exactRegistry(registry)))).output)
    }

    @Test("renderLocatingFailures maps to the default fail policy, which locates the failure")
    @available(*, deprecated, message: "Exercises the deprecated overloads")
    func locatedFailures() async throws {
        let template = try LiquidTemplate("line one\n{{ 1 | divided_by: 0 }}")
        await #expect(throws: (any Error).self) { try await engine.renderLocatingFailures(template) }
        do {
            _ = try await engine.renderReport(template)
            Issue.record("Expected a failure")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.issue.source?.line == 2)
        }
    }
}
