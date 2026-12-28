// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid

/// A check that found contract errors; findings are already on stdout.
struct CLIContractFailure: Error, CustomStringConvertible {
    let errors: Int
    var description: String { errors == 1 ? "1 contract error" : "\(errors) contract errors" }
}

/// `--contract-config`: named types, globals, partials and strictness for `liquid check`.
///
///     {"types": {"post": "schemas/post.json"}, "globals": ["site"], "partials": "snippets", "strict": false}
///
/// Paths are relative to the configuration file; `--partials` wins over `partials`.
struct CLIContractConfiguration {
    var schemaFiles: [String: URL] = [:]
    var partials: String?
    var globals: Set<String> = []
    var strict = false

    init() {}

    init(path: String) throws {
        let url = URL(fileURLWithPath: path)
        let text = try LiquidCommand.readText(path, maximumBytes: 1_048_576, isSource: false)
        let json: JSON
        do { json = try JSON.parse(text) } catch { throw CLIInputError("\(path): not valid JSON") }
        guard let object = json.objectValue else { throw CLIInputError("\(path): expected a JSON object") }
        for member in object.members {
            switch member.key.string {
            case "types":
                guard let types = member.value.objectValue else { throw CLIInputError("\(path): 'types' must be an object") }
                for type in types.members {
                    guard let file = type.value.stringValue else { throw CLIInputError("\(path): type '\(type.key.string)' must name a schema file") }
                    schemaFiles[type.key.string] = URL(fileURLWithPath: file, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
                }
            case "globals":
                guard let names = member.value.arrayValue?.compactMap(\.stringValue), names.count == member.value.arrayValue?.count
                else { throw CLIInputError("\(path): 'globals' must be an array of strings") }
                globals = Set(names)
            case "partials":
                guard let directory = member.value.stringValue else { throw CLIInputError("\(path): 'partials' must name a directory") }
                partials = URL(fileURLWithPath: directory, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
            case "strict":
                guard let value = member.value.booleanValue else { throw CLIInputError("\(path): 'strict' must be true or false") }
                strict = value
            default:
                throw CLIInputError("\(path): unknown key '\(member.key.string)'")
            }
        }
    }

    func schemas() throws -> [String: JSON] {
        var result: [String: JSON] = [:]
        for (name, url) in schemaFiles {
            let text = try LiquidCommand.readText(url.path, maximumBytes: 8_388_608, isSource: false)
            do { result[name] = try JSON.parse(text) } catch { throw CLIInputError("\(url.path): not valid JSON") }
        }
        return result
    }
}

extension LiquidCommand {
    static func writeContract(_ contract: LiquidTemplateContract?, format: String, namedTypes: [String: JSON] = [:]) throws {
        let output: String
        switch format {
        case "schema":
            let schema = try contract?.jsonSchema(namedTypes: namedTypes) ?? (try LiquidTemplateContract.emptySchema())
            output = String(decoding: try CLIJSON.pretty(schema), as: UTF8.self)
        case "json":
            output = String(decoding: try CLIJSON.pretty(try contractJSON(contract)), as: UTF8.self)
        default:
            guard let contract else { output = "No doc block."; break }
            var lines: [String] = []
            if let summary = contract.summary { lines.append(summary.replacingOccurrences(of: "\n", with: " ")) }
            for parameter in contract.parameters {
                var line = "@param \(parameter.type.map { "{\($0)} " } ?? "")"
                line += parameter.isRequired ? parameter.name : "[\(parameter.name)]"
                if let value = parameter.defaultValue { line += " default " + String(decoding: try CLIJSON.compact(try JSON(value)), as: UTF8.self) }
                if let summary = parameter.summary { line += " - " + summary.replacingOccurrences(of: "\n", with: " ") }
                lines.append(line)
            }
            for slot in contract.slots { lines.append("@slot \(slot.name)" + (slot.summary.map { " - " + $0 } ?? "")) }
            for part in contract.parts { lines.append("@part \(part.name)" + (part.summary.map { " - " + $0 } ?? "")) }
            output = lines.joined(separator: "\n")
        }
        try FileHandle.standardOutput.write(contentsOf: Data((output + "\n").utf8))
    }

    private static func contractJSON(_ contract: LiquidTemplateContract?) throws -> JSON {
        guard let contract else { return .null }
        func object(_ members: [(String, JSON)]) throws -> JSON {
            .object(try JSONObject(members: members.map { JSONMember($0.0, value: $0.1) }))
        }
        func optional(_ text: String?) -> JSON { text.map(JSON.string) ?? .null }
        return try object([
            ("summary", optional(contract.summary)),
            ("parameters", .array(try contract.parameters.map { parameter in
                try object([("name", .string(parameter.name)), ("type", optional(parameter.type?.description)),
                            ("required", .boolean(parameter.isRequired)),
                            ("default", try parameter.defaultValue.map { try JSON($0) } ?? .null),
                            ("summary", optional(parameter.summary))])
            })),
            ("slots", .array(try contract.slots.map { try object([("name", .string($0.name)), ("summary", optional($0.summary))]) })),
            ("parts", .array(try contract.parts.map { try object([("name", .string($0.name)), ("summary", optional($0.summary))]) })),
            ("examples", CLIJSON.strings(contract.examples)),
            ("annotations", .array(try contract.annotations.map { try object([("name", .string($0.name)), ("text", .string($0.text))]) }))
        ])
    }

    /// Writes findings as `path:line:column: severity: message [rule]`, which
    /// Xcode and SwiftPM show as diagnostics, or as JSON; throws when any is an error.
    static func writeFindings(_ findings: [LiquidContractFinding], path: String, sources: [LiquidSourceID: (String, String)],
                              format: String, report: URL?) throws {
        let output = try findingsText(findings, path: path, sources: sources, format: format)
        try FileHandle.standardOutput.write(contentsOf: Data(output.utf8))
        let errors = findings.filter { $0.severity == .error }.count
        if errors > 0 { throw CLIContractFailure(errors: errors) }
        // The report is written only for a passing check, so a build system that
        // treats it as the step's output reruns a failing check.
        if let report {
            let comment = output.split(separator: "\n").map { "// " + $0 }.joined(separator: "\n")
            try CLIFileSafety.write(Data("// Liquid contract check passed: \(path)\n\(comment)\n".utf8), to: report)
        }
    }

    static func findingsText(_ findings: [LiquidContractFinding], path: String, sources: [LiquidSourceID: (String, String)],
                             format: String) throws -> String {
        func position(_ range: LiquidSourceRange?) -> (file: String, line: Int, column: Int)? {
            guard let range else { return nil }
            let key: LiquidSourceID = range.template
            guard let (file, text) = sources[key] else { return nil }
            var line = 1, lineStart = 0, offset = 0
            for byte in text.utf8 {
                if offset == range.utf8.lowerBound { break }
                offset += 1
                if byte == 10 { line += 1; lineStart = offset }
            }
            return (file, line, range.utf8.lowerBound - lineStart + 1)
        }
        let output: String
        if format == "json" {
            let items: [JSON] = try findings.map { finding in
                var members = [JSONMember("rule", value: .string(finding.rule.rawValue)),
                               JSONMember("severity", value: .string(finding.severity.rawValue)),
                               JSONMember("message", value: .string(finding.message))]
                if let where_ = position(finding.range) {
                    members.append(JSONMember("file", value: .string(where_.file)))
                    members.append(JSONMember("line", value: .number(try JSONNumber(parsing: String(where_.line)))))
                    members.append(JSONMember("column", value: .number(try JSONNumber(parsing: String(where_.column)))))
                }
                return .object(try JSONObject(members: members))
            }
            output = String(decoding: try CLIJSON.pretty(.array(items)), as: UTF8.self) + "\n"
        } else {
            output = findings.map { finding in
                let where_ = position(finding.range).map { "\($0.file):\($0.line):\($0.column)" } ?? path
                return "\(where_): \(finding.severity.rawValue): \(finding.message) [\(finding.rule.rawValue)]\n"
            }.joined()
        }
        return output
    }
}

extension LiquidTemplateContract {
    /// The schema of a template without a doc block: an object with no declared inputs.
    static func emptySchema() throws -> JSON {
        .object(try JSONObject(members: [
            JSONMember("$schema", value: .string("https://json-schema.org/draft/2020-12/schema")),
            JSONMember("type", value: .string("object"))
        ]))
    }
}
