// SPDX-License-Identifier: Apache-2.0
import Liquid

private func hex(_ text: String) -> String {
    text.utf8.map { let value = String($0, radix: 16); return value.count == 1 ? "0" + value : value }.joined()
}

@main struct LiquidExactRegistryConsumer {
    /// The four report shapes: plain, recovering, measured, and recovering with metrics.
    private static func report(_ source: String, family: Int, engine: LiquidEngine, registry: LiquidTemplateRegistry,
                               context: LiquidObject = [:]) async throws -> LiquidRenderReport {
        let options = LiquidReportOptions(composition: .exactRegistry(registry),
                                          policy: family % 2 == 1 ? .recover : .fail, collectMetrics: family >= 2)
        return try await engine.renderReport(LiquidTemplate(source), context: context, options: options)
    }

    private static func partialName(_ issue: LiquidIssue) -> String? {
        if case .partial(let name)? = issue.source?.sourceID { return name }
        return nil
    }

    static func main() async throws {
        let engine = LiquidEngine()
        let entries: [LiquidTemplateRegistry.Entry] = try [.init("é", .raw("A")), .init("e\u{301}", .parsed(LiquidTemplate("B"))),
            .init("K", .raw("C")), .init("K", .raw("D")), .init("card.liquid", .raw("E")),
            .init("double.liquid.liquid", .parsed(LiquidTemplate("F")))]
        let registry = try LiquidTemplateRegistry(entries)
        let requests = ["é", "e\u{301}", "K", "K", "card", "double.liquid"]
        for family in 0..<4 {
            for (index, request) in requests.enumerated() {
                let result = try await report("{% include '\(request)' %}", family: family, engine: engine, registry: registry)
                let expected = ["A", "B", "C", "D", "E", "F"][index]
                precondition(result.output.utf8.elementsEqual(expected.utf8) && result.diagnostics.isEmpty)
                precondition((result.metrics != nil) == (family >= 2))
                guard let selected = try registry.resolve(request) else { preconditionFailure("Public resolution missing") }
                precondition(selected.entryIndex == index)
                print(["RUNTIME", String(family), hex(request), String(index), String(selected.entryIndex), hex(selected.name), hex(expected), hex(result.output)].joined(separator: "\t"))
            }
        }
        let nested = try LiquidTemplateRegistry([.init("é", .raw("A{% include 'e\u{301}' %}")), .init("e\u{301}", .raw("B{% render 'K' %}")), .init("K", .raw("C{% render 'K' %}")), .init("K", .raw("D"))])
        let nestedOutput = try await report("{% include selected %}", family: 0, engine: engine, registry: nested, context: ["selected": "é"])
        precondition(nestedOutput.output == "ABCD")
        let allParsed = try LiquidTemplateRegistry([.init("p", .parsed(LiquidTemplate("π")))])
        let mixed = try LiquidTemplateRegistry([.init("p", .parsed(LiquidTemplate("π"))), .init("unused", .raw("z"))])
        let source = "L{% include 'p' %}"
        let root = try LiquidTemplate(source)
        let rawGraph = try engine.inspectDependencies(template: source, registry: allParsed)
        let parsedGraph = try engine.inspectDependencies(root, registry: allParsed)
        precondition(rawGraph == parsedGraph && rawGraph.nodes.count == 2 && rawGraph.edges.count == 1)
        precondition(rawGraph.edges[0].requestedName == "p" && rawGraph.edges[0].resolvedName == "p")
        print("U3_TWO_PUBLIC_GRAPH_APIS\tPASS")
        for (label, value, expectedParse) in [("all-parsed", allParsed, false), ("mixed", mixed, true)] {
            let result = try await engine.renderReport(root, options: LiquidReportOptions(composition: .exactRegistry(value), collectMetrics: true))
            guard let metrics = result.metrics else { preconditionFailure("Expected metrics") }
            precondition(result.output == "Lπ" && (metrics.parseDuration != nil) == expectedParse)
            print(["METRICS", label, String(metrics.sourceBytes), String(expectedParse), String(metrics.parseDuration != nil), hex(result.output), String(metrics.renderSteps), String(metrics.loopIterations), String(metrics.admittedValues), String(metrics.outputBytes)].joined(separator: "\t"))
        }
        let capacity = try LiquidTemplateRegistry([.init("p", .raw("P"))], limits: .init(nameUTF8Bytes: 1))
        do {
            _ = try await report("{% include alias %}", family: 3, engine: engine, registry: capacity, context: ["alias": "p"])
            preconditionFailure("Capacity became fallback success")
        } catch let failure as LiquidOperationFailure {
            precondition(failure.issue.code == .limitExceeded); print("ERROR\tname-capacity\tTERMINAL")
        }
        let recover = try LiquidEngine(filters: [LiquidFilter("deny") { _, _, _ in throw LiquidFilterFailure("synthetic recoverable") }])
        let bad = try LiquidTemplateRegistry([.init("é.liquid", .raw("{{ '' | deny }}")), .init("e\u{301}", .raw("{{ '' | deny }}"))])
        let result = try await report("{% render 'é' %}{% render 'e\u{301}' %}", family: 3, engine: recover, registry: bad)
        precondition(result.diagnostics.count == 2)
        for (diagnostic, expectedName) in zip(result.diagnostics, ["é.liquid", "e\u{301}"]) {
            precondition(partialName(diagnostic)?.utf8.elementsEqual(expectedName.utf8) == true)
            print(["DIAGNOSTIC", hex(expectedName), hex(partialName(diagnostic) ?? "")].joined(separator: "\t"))
        }
        let legacy = try await engine.render(template: "{{ value }}", context: ["value": "legacy"])
        precondition(legacy == "legacy")
        print("U2_REPORT_REGISTRY_APIS\tPASS")
    }
}
