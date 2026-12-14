// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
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
        let output: Data
        if format == "json" {
            output = try CLIJSON.pretty(result.json)
        } else {
            // JSON notation keeps arbitrary supplied names unambiguous in text, too.
            func json(_ value: JSON) throws -> String { String(decoding: try CLIJSON.compact(value), as: UTF8.self) }
            var lines = ["Partial dependencies:"]
            for node in result.nodes { lines.append("Node: " + (try json(node.id.json))) }
            for value in result.edges { lines.append("Edge: " + (try json(value.json))) }
            lines.append("Dynamic references: " + (try json(.array(try result.dynamicReferences.map { try $0.json }))))
            lines.append("Cycles: " + (try json(.array(try result.cycles.map { .array(try $0.map { try $0.json }) }))))
            output = Data(lines.joined(separator: "\n").utf8)
        }
        try FileHandle.standardOutput.write(contentsOf: output + Data([10]))
    }
}
