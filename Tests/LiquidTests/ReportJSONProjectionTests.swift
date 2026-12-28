// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
@_spi(LiquidTools) import Liquid
import Testing

/// Frozen copies of the 3.0 CLI document builders (Sources/LiquidCLI before WP4/WP5),
/// kept as the golden oracle for the projections. Do not change them.
private enum Historical30CLI {
    static func inspection(_ result: LiquidTemplateInspection) -> [String: Any] {
        ["schemaVersion": 1, "variableRoots": result.variableRoots, "filterNames": result.filterNames,
         "literalPartialNames": result.literalPartialNames, "hasDynamicPartials": result.hasDynamicPartials]
    }
    static func id(_ value: LiquidDependencyNodeID) -> [String: Any] {
        switch value {
        case .root: ["kind": "root"]
        case .partial(let name): ["kind": "partial", "name": name]
        }
    }
    static func edge(_ value: LiquidDependencyEdge) -> [String: Any] {
        ["origin": id(value.origin), "requestedName": value.requestedName,
         "resolvedName": value.resolvedName.map { $0 as Any } ?? NSNull()]
    }
    static func dependencies(_ result: LiquidDependencyInspection) -> [String: Any] {
        ["kind": "liquid.dependencies", "schemaVersion": 1,
         "nodes": result.nodes.map { node in
             ["id": id(node.id), "inspection": [
                 "variableRoots": node.inspection.variableRoots, "filterNames": node.inspection.filterNames,
                 "literalPartialNames": node.inspection.literalPartialNames,
                 "hasDynamicPartials": node.inspection.hasDynamicPartials]] as [String: Any]
         },
         "edges": result.edges.map(edge), "missingReferences": result.missingReferences.map(edge),
         "dynamicReferences": result.dynamicReferences.map(id), "cycles": result.cycles.map { $0.map(id) }]
    }
    static func metrics(_ metrics: LiquidRenderMetrics) throws -> [String: Any] {
        func nanoseconds(_ duration: Duration) -> Int64 {
            duration.components.seconds * 1_000_000_000 + duration.components.attoseconds / 1_000_000_000
        }
        return ["schemaVersion": 1, "totalNanoseconds": nanoseconds(metrics.totalDuration),
                "parseNanoseconds": metrics.parseDuration.map { nanoseconds($0) as Any } ?? NSNull(),
                "sourceBytes": metrics.sourceBytes, "outputBytes": metrics.outputBytes,
                "renderSteps": metrics.renderSteps, "loopIterations": metrics.loopIterations,
                "admittedValues": metrics.admittedValues]
    }
}

@Suite("WP4 JSON projections of CLI reports")
struct ReportJSONProjectionTests {
    /// The compact 3.0 bytes (sorted keys, unescaped slashes) equal the projection
    /// written compactly in insertion order, and the pretty 3.0 output parses to the
    /// same value with the same member order.
    private func expectGolden(_ projection: JSON, _ historical: Any) throws {
        let compact = try JSONSerialization.data(withJSONObject: historical, options: [.sortedKeys, .withoutEscapingSlashes])
        let written = try JSONWriter(options: .init(keyOrder: .insertion, numberStyle: .preserved)).write(projection)
        #expect(written == compact, "\(String(decoding: compact, as: UTF8.self)) vs \(String(decoding: written, as: UTF8.self))")
        let pretty = try JSONSerialization.data(withJSONObject: historical, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let reparsed = try JSON.parse(pretty)
        #expect(reparsed == projection)
        #expect(try JSONWriter(options: .init(keyOrder: .insertion, numberStyle: .preserved)).write(reparsed) == written)
    }

    @Test func templateInspectionMatchesThe30Document() throws {
        let engine = LiquidEngine()
        for source in ["", "{{ a.b | upcase }}{% render 'x/y' %}{% include name %}", "{{ é | default: 'ü\u{1}' }}"] {
            let inspection = try engine.inspect(template: source)
            try expectGolden(try inspection.json, Historical30CLI.inspection(inspection))
        }
    }

    @Test func dependencyInspectionMatchesThe30Document() throws {
        let result = try LiquidEngine().inspectDependencies(
            template: "{% render 'a' %}{% render 'missing/one' %}{% include dynamic %}",
            templates: ["a": "{% render 'b' %}{{ x }}", "b": "{% render 'a' %}{{ y | size }}"])
        #expect(!result.cycles.isEmpty && !result.missingReferences.isEmpty && !result.dynamicReferences.isEmpty)
        try expectGolden(try result.json, Historical30CLI.dependencies(result))
        try expectGolden(try LiquidEngine().inspectDependencies(template: "plain").json,
                         Historical30CLI.dependencies(try LiquidEngine().inspectDependencies(template: "plain")))
    }

    @Test func renderMetricsMatchThe30Document() async throws {
        let measured = try await LiquidEngine().renderWithMetrics(template: "{% for i in (1..3) %}{{ i }}{% endfor %}")
        try expectGolden(try measured.metrics.json, try Historical30CLI.metrics(measured.metrics))
        let parsed = try await LiquidEngine().renderWithMetrics(try LiquidTemplate("x"))
        try expectGolden(try parsed.metrics.json, try Historical30CLI.metrics(parsed.metrics))
        guard case .object(let object) = try measured.metrics.json else { Issue.record("Expected object"); return }
        #expect(object.members.map(\.key.string) == ["admittedValues", "loopIterations", "outputBytes", "parseNanoseconds",
                                                    "renderSteps", "schemaVersion", "sourceBytes", "totalNanoseconds"])
    }

    @Test func integersKeepTheirDecimalSpelling() throws {
        let writer = JSONWriter(options: .init(numberStyle: .preserved))
        #expect(try writer.writeString(JSON([40, 1_000_000, .integer(.min), 2.5] as LiquidValue)) == "[40,1000000,-9223372036854775808,2.5]")
    }
}
