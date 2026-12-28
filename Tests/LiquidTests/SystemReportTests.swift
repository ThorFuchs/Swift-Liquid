// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private func p(_ root: String, _ steps: LiquidFieldPath.Step...) -> LiquidFieldPath { LiquidFieldPath(root, steps: steps) }

@Suite("Closed system report rendering", .liquidTimeLimit(.minutes(1)))
struct SystemReportTests {
    private func environment() throws -> LiquidSystemEnvironment {
        let descriptor = try LiquidSystemDescriptor([.init("title", .text("Child"))])
        let post: (String) -> LiquidSystemValue = { title in
            .object([.init("title", .ordinary(.string(title))), .init("slug", .ordinary(.string(title.lowercased())))])
        }
        let child: LiquidSystemValue = .decorated(.init(primary: .ordinary(.string("B")), descriptor: descriptor))
        return try LiquidSystemEnvironment([
            .init("site", .object([.init("posts", .array([post("A"), post("B")])), .init("child", child)])),
            .init("page", .ordinary(.object(["title": "Home"]))),
        ])
    }

    private let source = "{% for post in site.posts %}{% render 'card', post: post %}{% endfor %}|{{ page.title }}|{{ site.child.$descriptor.title }}"

    private func registry() throws -> LiquidTemplateRegistry {
        try LiquidTemplateRegistry([.init("card", .raw("[{{ post.title }}]")), .init("unused", .raw("{{ nothing }}"))])
    }

    @Test func outputMatchesTheClosedSystemRender() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate(source, syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        let plain = try await engine.render(root, environment: environment(), registry: registry())
        #expect(plain == "[A][B]|Home|Child")
        let report = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                                   options: .init(collectMetrics: true))
        #expect(report.output == plain)
        #expect(report.diagnostics.isEmpty && report.origins == nil && report.reads == nil)
        let metrics = try #require(report.metrics)
        #expect(metrics.outputBytes == plain.utf8.count)
        #expect(metrics.sourceBytes == source.utf8.count + "[{{ post.title }}]".utf8.count + "{{ nothing }}".utf8.count)
    }

    @Test func readSetsStartAtTheEnvironmentRoots() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate(source, syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        let report = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                                   options: .init(recordReads: LiquidReadRecording()))
        #expect(report.output == "[A][B]|Home|Child")
        let reads = try #require(report.reads)
        #expect(reads.enumerations == [p("site", .key("posts"))])
        #expect(reads.values.isSuperset(of: [p("site", .key("posts"), .index(0), .key("title")),
                                             p("site", .key("posts"), .index(1), .key("title")),
                                             p("page", .key("title"))]))
        #expect(reads.partials == ["card"])
        #expect(reads.missing.isEmpty && reads.opaque.isEmpty && !reads.isTruncated)
    }

    @Test func originsCoverTheOutputAndNameEnvironmentPaths() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate(source, syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        let report = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                                   options: .init(recordOrigins: LiquidOriginRecording()))
        #expect(report.output == "[A][B]|Home|Child")
        let origins = try #require(report.origins)
        var next = 0
        for segment in origins.segments {
            #expect(segment.output.lowerBound == next)
            next = segment.output.upperBound
        }
        #expect(next == report.output.utf8.count)
        let named = origins.segments.compactMap { segment -> LiquidFieldPath? in
            if case .value(let path) = segment.inputs { return path }
            return nil
        }
        #expect(named.contains(p("site", .key("posts"), .index(1), .key("title"))))
        #expect(named.contains(p("page", .key("title"))))
    }

    @Test func sinkReceivesTheSameBytes() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate(source, syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        let sink = LiquidStringSink()
        let report = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                                   options: .init(recordReads: LiquidReadRecording()), into: sink)
        #expect(report.output.isEmpty)
        #expect(await sink.output == "[A][B]|Home|Child")
        #expect(report.outputByteCount == "[A][B]|Home|Child".utf8.count)
        #expect(report.reads?.partials == ["card"])
    }

    @Test func profileCompositionAndHostObjectsAreChecked() async throws {
        let engine = LiquidEngine()
        let standard = try LiquidTemplate("{{ page.title }}", syntaxMode: .strict2)
        await #expect(throws: LiquidSystemError.incompatibleProfile) {
            _ = try await engine.renderReport(standard, environment: try environment(), registry: try registry())
        }
        let root = try LiquidTemplate("{{ page.title }}", syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        let mixed = try LiquidTemplateRegistry([.init("unused", .parsed(standard))])
        await #expect(throws: LiquidSystemError.incompatibleProfile) {
            _ = try await engine.renderReport(root, environment: try environment(), registry: mixed)
        }
        do {
            _ = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                              options: .init(composition: .lazySources(["card": "x"], resolver: nil)))
            Issue.record("A second composition was admitted")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
        let host = LiquidHostObject("extra", properties: [LiquidHostProperty("x") { "y" }])
        do {
            _ = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                              options: .init(hostObjects: [host]))
            Issue.record("Host objects were admitted")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
        // The context route still points closed system templates here.
        do {
            _ = try await engine.renderReport(root, context: [:])
            Issue.record("The context route admitted a closed system template")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .invalidConfiguration)
            #expect(failure.issue.message.contains("renderReport(_:environment:registry:options:)"))
        }
    }

    @Test(arguments: [LiquidExecutionPolicy.fail, .recover])
    func availabilityErrorsStayTyped(policy: LiquidExecutionPolicy) async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate("{{ site.child.$plain }}", syntaxMode: .strict2, extensionProfile: .closedSystemV1)
        do {
            _ = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                              options: .init(policy: policy))
            Issue.record("An unrequested representation rendered")
        } catch let error as LiquidSystemError {
            #expect(error == .unavailable(property: .plain, state: .notRequested))
        }
    }

    @Test func recoverableRuntimeErrorsBecomeDiagnostics() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate("a{{ 1 | divided_by: 0 }}b", syntaxMode: .lax, extensionProfile: .closedSystemV1)
        let report = try await engine.renderReport(root, environment: environment(), registry: registry(),
                                                   options: .init(policy: .recover))
        #expect(report.hasErrors)
        #expect(report.output.hasPrefix("a") && report.output.hasSuffix("b"))
        do {
            _ = try await engine.renderReport(root, environment: environment(), registry: registry())
            Issue.record("A runtime error rendered under .fail")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .runtime) }
    }
}
