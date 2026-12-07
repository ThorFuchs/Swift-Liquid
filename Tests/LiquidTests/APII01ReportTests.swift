import Testing
import Liquid

private actor APII01Trace {
    private var values: [String] = []
    func append(_ value: String) { values.append(value) }
    func snapshot() -> [String] { values }
}

@Suite struct APII01ReportTests {
    @Test func compileAndSimpleReport() async throws {
        let engine = LiquidEngine()
        let template = try engine.compile("Hello, {{ name }}!")
        let report = try await engine.renderReport(template, context: ["name": "Ada"])
        #expect(report.output == "Hello, Ada!")
        #expect(report.diagnostics.isEmpty)
        #expect(!report.hasErrors)
        #expect(report.metrics == nil)
    }

    @Test func lazyPartialAndHostMetricsShareOneExecution() async throws {
        let trace = APII01Trace()
        let host = LiquidHostObject("article", properties: [LiquidHostProperty("title") {
            await trace.append("host"); return "T"
        }])
        let root = try LiquidTemplate("{{ article.title }}{% render 'p' %}")
        let options = LiquidReportOptions(composition: .lazySources(["p": "P", "unused": "{% if %}"], resolver: nil),
                                          hostObjects: [host], policy: .fail, collectMetrics: true)
        let result = try await LiquidEngine().renderReport(root, options: options)
        #expect(result.output == "TP")
        #expect(result.metrics != nil)
        #expect(result.metrics?.parseDuration == nil)
        #expect(await trace.snapshot() == ["host"])
    }

    @Test func exactRegistryRejectsHostBeforeCallbacks() async throws {
        let trace = APII01Trace()
        let host = LiquidHostObject("article", properties: [LiquidHostProperty("title") {
            await trace.append("host"); return "T"
        }])
        let root = try LiquidTemplate("{{ article.title }}")
        let registry = try LiquidTemplateRegistry([.init("unused", .raw("{% if %}"))])
        do {
            _ = try await LiquidEngine().renderReport(root, options: .init(composition: .exactRegistry(registry), hostObjects: [host]))
            Issue.record("Expected invalid-configuration failure")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .invalidConfiguration)
            #expect(failure.issue.phase == .admission)
        }
        #expect(await trace.snapshot().isEmpty)
    }

    @Test func recoverableFilterCarriesOrigin() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("deny") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let root = try LiquidTemplate("A{{ 'x' | deny }}B")
        let report = try await engine.renderReport(root, options: .init(policy: .recover, collectMetrics: true))
        #expect(report.hasErrors)
        #expect(report.diagnostics.count == 1)
        #expect(report.diagnostics.first?.code == .recoverableHost)
        #expect(report.output.contains("witness"))
        #expect(report.metrics != nil)
    }

    @Test func foreignLiquidErrorIsNotProjected() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in throw LiquidError.invalidValue("from callback") }])
        let root = try LiquidTemplate("{{ 'x' | foreign }}")
        for policy in [LiquidExecutionPolicy.fail, .recover] {
            do {
                _ = try await engine.renderReport(root, options: .init(policy: policy))
                Issue.record("Expected original callback error")
            } catch LiquidError.invalidValue(let message) {
                #expect(message == "from callback")
            } catch { Issue.record("Foreign callback error changed: \(error)") }
        }
    }

    @Test func cancellationRemainsCancellation() async throws {
        let template = try LiquidTemplate("OK")
        let task = Task { () throws -> LiquidRenderReport in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LiquidEngine().renderReport(template)
        }
        do { _ = try await task.value; Issue.record("Expected cancellation") }
        catch is CancellationError {} catch { Issue.record("Wrong error: \(error)") }
    }
}
