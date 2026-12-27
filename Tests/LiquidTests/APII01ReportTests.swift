import Testing
@_spi(LiquidTools) import Liquid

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
            } catch let liquidError as LiquidError where liquidError.code == .invalidValue { let message = liquidError.message;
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

extension APII01ReportTests {
    @Test func parsedClosedProfileIsRejectedBeforeHostEffects() async throws {
        let trace = APII01Trace()
        let host = LiquidHostObject("article", properties: [LiquidHostProperty("title") {
            await trace.append("host"); return "T"
        }])
        let root = try LiquidTemplate("{{ article.title }}")
        let closed = try LiquidTemplate("P", extensionProfile: .closedSystemV1)
        do {
            _ = try await LiquidEngine().renderReport(root, options: .init(composition: .parsed(["unused": closed]), hostObjects: [host]))
            Issue.record("Expected incompatible parsed partial to be rejected")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
        #expect(await trace.snapshot().isEmpty)
    }

    @Test func registryClosedProfileIsRejected() async throws {
        let root = try LiquidTemplate("root")
        let closed = try LiquidTemplate("P", extensionProfile: .closedSystemV1)
        let registry = try LiquidTemplateRegistry([.init("unused", .parsed(closed))])
        do {
            _ = try await LiquidEngine().renderReport(root, options: .init(composition: .exactRegistry(registry)))
            Issue.record("Expected incompatible registry partial to be rejected")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
    }

    @Test func exactRegistryParsesUnusedPartialAndRespectsMode() async throws {
        let root = try LiquidTemplate("root")
        let invalid = try LiquidTemplateRegistry([.init("unused", .raw("{% if %}"))])
        do { _ = try await LiquidEngine().renderReport(root, options: .init(composition: .exactRegistry(invalid)))
            Issue.record("Expected invalid unused partial")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .syntax)
            #expect(failure.issue.phase == .compilation)
            // API-I02 retains the declared exact-registry partial identity;
            // API-I01's original nil expectation remains in its predecessor.
            if let source = failure.issue.source {
                if case .partial(let name) = source.sourceID { #expect(name == "unused") }
                else { Issue.record("Expected partial identity") }
                if case .unavailable = source.extent {} else { Issue.record("Unexpected source extent") }
            } else { Issue.record("Expected partial source") }
        }
        let modeSensitive = try LiquidTemplateRegistry([.init("unused", .raw("{{ name trailing }}"))])
        _ = try await LiquidEngine().renderReport(root, options: .init(composition: .exactRegistry(modeSensitive, syntaxMode: .lax)))
        do { _ = try await LiquidEngine().renderReport(root, options: .init(composition: .exactRegistry(modeSensitive, syntaxMode: .strict)))
            Issue.record("Expected strict raw entry failure")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .syntax) }
    }

    @Test func reportRoutesAndMetrics() async throws {
        let engine = LiquidEngine()
        let root = try LiquidTemplate("A{% render 'p' %}B")
        let parsed = try LiquidTemplate("P")
        let registry = try LiquidTemplateRegistry([.init("p", .parsed(parsed))])
        let variants: [LiquidComposition] = [.parsed(["p": parsed]), .lazySources(["p": "P"], resolver: nil), .exactRegistry(registry)]
        for variant in variants {
            for policy in [LiquidExecutionPolicy.fail, .recover] {
                for measured in [false, true] {
                    let report = try await engine.renderReport(root, options: .init(composition: variant, policy: policy, collectMetrics: measured))
                    #expect(report.output == "APB")
                    #expect(report.diagnostics.isEmpty)
                    #expect((report.metrics != nil) == measured)
                    if let metrics = report.metrics {
                        #expect(metrics.outputBytes == 3)
                        #expect(metrics.sourceBytes == root.source.utf8.count + 1)
                    }
                }
            }
        }
    }

    @Test func hostRecoverableAndForeignErrorsRemainDistinct() async throws {
        let root = try LiquidTemplate("{{ object.value }}")
        let recoverable = LiquidHostObject("object", properties: [LiquidHostProperty("value") { throw LiquidHostFailure("host failure") }])
        let recovered = try await LiquidEngine().renderReport(root, options: .init(hostObjects: [recoverable], policy: .recover))
        #expect(recovered.diagnostics.first?.code == .recoverableHost)
        #expect(recovered.output.contains("host failure"))
        let foreign = LiquidHostObject("object", properties: [LiquidHostProperty("value") { throw LiquidError.limitExceeded("callback-owned") }])
        do { _ = try await LiquidEngine().renderReport(root, options: .init(hostObjects: [foreign], policy: .recover))
            Issue.record("Expected original callback error")
        } catch let liquidError as LiquidError where liquidError.code == .limitExceeded { let name = liquidError.message; #expect(name == "callback-owned") }
        catch { Issue.record("Wrong callback error: \(error)") }
    }
}

extension APII01ReportTests {
    @Test func sourceLimitAndInvalidConfigurationAreDistinguished() async throws {
        let template = try LiquidTemplate("two bytes")
        let constrained = LiquidEngine(limits: LiquidLimits(sourceBytes: 1))
        do { _ = try await constrained.renderReport(template); Issue.record("Expected source limit") }
        catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .limitExceeded)
            #expect(failure.issue.phase == .admission)
            if case .sourceBytes? = failure.issue.resource {} else { Issue.record("Wrong resource") }
        }
        let invalid = LiquidEngine(limits: LiquidLimits(outputBytes: 0))
        do { _ = try await invalid.renderReport(template); Issue.record("Expected invalid configuration") }
        catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .invalidConfiguration) }
    }

    @Test func strictFilterRuntimeFailureIsStructured() async throws {
        let template = try LiquidTemplate("{{ x | no_such_filter }}")
        let engine = LiquidEngine(strictFilters: true)
        do { _ = try await engine.renderReport(template); Issue.record("Expected strict filter failure") }
        catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .runtime)
            #expect(failure.issue.phase == .rendering)
        }
    }

    @Test func lazyPartialSyntaxErrorIsNotReportedAsRuntime() async throws {
        let template = try LiquidTemplate("{% render 'bad' %}")
        do { _ = try await LiquidEngine().renderReport(template, options: .init(composition: .lazySources(["bad": "{% if %}"], resolver: nil)))
            Issue.record("Expected partial syntax failure")
        } catch let failure as LiquidOperationFailure {
            #expect(failure.issue.code == .syntax)
            #expect(failure.issue.phase == .compilation)
            // API-I02 preserves the selected partial identity. The original nil
            // expectation remains in the retained API-I01 predecessor commit.
            if let source = failure.issue.source {
                if case .partial(let name) = source.sourceID { #expect(name == "bad") }
                else { Issue.record("Expected partial identity") }
                if case .unavailable = source.extent {} else { Issue.record("Unexpected source extent") }
            } else { Issue.record("Expected partial source") }
        }
    }

    @Test func compileUsesEngineSourceLimits() throws {
        let engine = LiquidEngine(limits: LiquidLimits(sourceBytes: 1))
        do { _ = try engine.compile("too long"); Issue.record("Expected source limit") }
        catch let liquidError as LiquidError where liquidError.code == .limitExceeded { let name = liquidError.message; #expect(name == "sourceBytes") }
    }
}

extension APII01ReportTests {
    @Test func parsedSourceIsRevalidatedForExecutingEngine() async throws {
        let source = "{% if false %}{% if true %}X{% endif %}{% endif %}"
        let root = try LiquidTemplate(source, limits: LiquidLimits(nestingDepth: 12))
        let engine = LiquidEngine(limits: LiquidLimits(nestingDepth: 2))
        do { _ = try await engine.renderReport(root); Issue.record("Expected parsed-root nesting rejection") }
        catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .limitExceeded) }
        let shallow = try LiquidTemplate("OK")
        do { _ = try await engine.renderReport(shallow, options: .init(composition: .parsed(["unused": root])))
            Issue.record("Expected parsed-partial nesting rejection")
        } catch let failure as LiquidOperationFailure { #expect(failure.issue.code == .limitExceeded) }
    }
}

extension APII01ReportTests {
    @Test func callbackThrownSyntaxAndCancellationRemainUnchanged() async throws {
        let syntax = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in
            throw LiquidError.syntax(message: "callback syntax", line: 7, column: 8)
        }])
        let root = try LiquidTemplate("{{ 'x' | foreign }}")
        do { _ = try await syntax.renderReport(root, options: .init(policy: .recover)); Issue.record("Expected callback syntax error") }
        catch let liquidError as LiquidError where liquidError.code == .syntax { let message = liquidError.message, line = liquidError.line, column = liquidError.column;
            #expect(message == "callback syntax")
            #expect(line == 7)
            #expect(column == 8)
        } catch { Issue.record("Changed error: \(error)") }
        let cancelled = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in throw CancellationError() }])
        do { _ = try await cancelled.renderReport(root, options: .init(policy: .recover)); Issue.record("Expected cancellation") }
        catch is CancellationError {} catch { Issue.record("Changed cancellation: \(error)") }
    }

    @Test func recoveredIssueDoesNotInventSourceBytes() async throws {
        let engine = try LiquidEngine(filters: [LiquidFilter("deny") { _, _, _ in throw LiquidFilterFailure("witness") }])
        let root = try LiquidTemplate("A{{ 'x' | deny }}B")
        let report = try await engine.renderReport(root, options: .init(policy: .recover))
        let issue = try #require(report.diagnostics.first)
        #expect(issue.phase == .rendering)
        if let source = issue.source {
            if case .root = source.sourceID {} else { Issue.record("Expected root source") }
            if case .unavailable = source.extent {} else { Issue.record("Unverified extent") }
            #expect(source.column == nil)
            #expect(source.line == 1)
        }
    }
}

extension APII01ReportTests {
    @Test func recoverableTypesRemainBoundToTheirOwnCallbackKind() async throws {
        let filterEngine = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in throw LiquidHostFailure("filter foreign") }])
        let filterRoot = try LiquidTemplate("{{ 'x' | foreign }}")
        do { _ = try await filterEngine.renderReport(filterRoot, options: .init(policy: .recover)); Issue.record("Expected foreign host error") }
        catch let failure as LiquidHostFailure { #expect(failure.message == "filter foreign") }
        catch { Issue.record("Unexpected filter error: \(error)") }

        let hostRoot = try LiquidTemplate("{{ object.value }}")
        let host = LiquidHostObject("object", properties: [LiquidHostProperty("value") { throw LiquidFilterFailure("host foreign") }])
        do { _ = try await LiquidEngine().renderReport(hostRoot, options: .init(hostObjects: [host], policy: .recover)); Issue.record("Expected foreign filter error") }
        catch let failure as LiquidFilterFailure { #expect(failure.message == "host foreign") }
        catch { Issue.record("Unexpected host error: \(error)") }
    }
}
