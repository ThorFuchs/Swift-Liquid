// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid

extension LiquidCommand {
    /// File discovery belongs to the CLI. Admit the complete bundle before parsing any partial.
    static func readDependencyPartials(_ files: [PartialFile], rootSourceBytes: Int) throws -> [String: String] {
        var sourceRemaining = LiquidLimits.default.sourceBytes - rootSourceBytes
        var partials: [String: String] = [:]
        for file in files {
            try Task.checkCancellation()
            let source = try readText(file.url.path, maximumBytes: sourceRemaining)
            sourceRemaining -= source.utf8.count
            partials[file.name] = source
        }
        try Task.checkCancellation()
        return partials
    }

    static func writeDependencies(_ result: LiquidDependencyInspection, format: String) throws {
        func id(_ value: LiquidDependencyNodeID) -> [String: Any] {
            switch value {
            case .root: ["kind": "root"]
            case .partial(let name): ["kind": "partial", "name": name]
            }
        }
        func edge(_ value: LiquidDependencyEdge) -> [String: Any] {
            ["origin": id(value.origin), "requestedName": value.requestedName,
             "resolvedName": value.resolvedName.map { $0 as Any } ?? NSNull()]
        }
        let object: [String: Any] = [
            "kind": "liquid.dependencies", "schemaVersion": 1,
            "nodes": result.nodes.map { node in
                ["id": id(node.id), "inspection": [
                    "variableRoots": node.inspection.variableRoots, "filterNames": node.inspection.filterNames,
                    "literalPartialNames": node.inspection.literalPartialNames,
                    "hasDynamicPartials": node.inspection.hasDynamicPartials]] as [String: Any]
            },
            "edges": result.edges.map(edge), "missingReferences": result.missingReferences.map(edge),
            "dynamicReferences": result.dynamicReferences.map(id), "cycles": result.cycles.map { $0.map(id) }
        ]
        let output: Data
        if format == "json" {
            output = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } else {
            // JSON notation keeps arbitrary supplied names unambiguous in text, too.
            func json(_ value: Any) throws -> String {
                String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
            }
            var lines = ["Partial dependencies:"]
            for node in result.nodes { lines.append("Node: " + (try json(id(node.id)))) }
            for value in result.edges { lines.append("Edge: " + (try json(edge(value)))) }
            lines.append("Dynamic references: " + (try json(result.dynamicReferences.map(id))))
            lines.append("Cycles: " + (try json(result.cycles.map { $0.map(id) })))
            output = Data(lines.joined(separator: "\n").utf8)
        }
        try FileHandle.standardOutput.write(contentsOf: output + Data([10]))
    }
}
