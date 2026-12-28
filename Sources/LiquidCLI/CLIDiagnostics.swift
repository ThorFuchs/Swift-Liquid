// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid

struct CLIError: Error, CustomStringConvertible {
    let description: String
    let code: String
    init(_ description: String, code: String = "cli.usage.invalid") { self.description = description; self.code = code }
}

struct CLIParsingFailure: Error {
    let underlying: LiquidError
    let partialName: String?
}

enum CLIStage: String { case arguments, input, compilation, rendering, inspection, output }

struct CLIDiagnostics {
    static let maximum = 65_536
    /// Select JSON only for one unambiguous selector before the end-of-options marker.
    static func jsonSelected(_ args: [String]) -> Bool {
        var selected: String?; var count = 0; var i = 0
        while i < args.count && args[i] != "--" {
            if args[i] == "--diagnostics" {
                count += 1
                if count > 1 { return false }
                if i + 1 < args.count && !args[i + 1].hasPrefix("--") { selected = args[i + 1]; i += 1 }
            }
            i += 1
        }
        return count == 1 && selected == "json"
    }

    static func issue(_ error: Error, stage: CLIStage) -> (Int32, [String: Any]) {
        func item(_ code: String, _ phase: String, _ message: String) -> [String: Any] {
            ["code": code, "phase": phase, "severity": "error", "message": message]
        }
        if let e = error as? LiquidDependencySyntaxFailure {
            let (status, base) = issue(e.error, stage: .compilation)
            if e.error.supportsCompilationSourceProjection {
                var value = base
                var source: [String: Any] = ["extent": "unavailable"]
                switch e.sourceID { case .root: source["role"] = "root"; case .partial(let name): source["role"] = "partial"; source["name"] = name }
                value["source"] = source
                return (status, value)
            }
            return (status, base)
        }
        if let e = error as? CLIParsingFailure {
            let (status, base) = issue(e.underlying, stage: .compilation)
            if e.underlying.supportsCompilationSourceProjection {
                var value = base
                var source: [String: Any] = ["role": e.partialName == nil ? "root" : "partial", "extent": "unavailable"]
                if let name = e.partialName { source["name"] = name }
                value["source"] = source
                return (status, value)
            }
            return (status, base)
        }
        if let e = error as? CLIError { return (2, item(e.code, "arguments", e.description)) }
        if let e = error as? CLIInputError { return (3, item("cli.input.invalid", "input", e.description)) }
        if let e = error as? CLIContractFailure { return (9, item("cli.contract.failed", "inspection", e.description)) }
        if error is CancellationError { return (8, item("cli.cancelled", stage.rawValue, "Operation cancelled")) }
        if let failure = error as? LiquidError, !failure.isLegacyForm {
            let issue = failure.issue
            if let source = issue.source {
                let validCoordinates = (source.line.map { $0 > 0 } ?? true) && (source.column.map { $0 > 0 } ?? true)
                let validExtent: Bool
                switch source.extent {
                case .unavailable: validExtent = true
                case .point(let start): validExtent = start >= 0
                case .exact(let start, let end), .containing(let start, let end): validExtent = start >= 0 && end >= start
                }
                if !validCoordinates || !validExtent { return (70, item("cli.internal", stage.rawValue, "Invalid diagnostic source coordinates")) }
            }
            var value = item(issue.code.rawValue, issue.phase.rawValue, issue.message)
            if let source = issue.source {
                var loc: [String: Any] = [:]
                switch source.sourceID { case .root: loc["role"] = "root"; case .partial(let name): loc["role"] = "partial"; loc["name"] = name }
                switch source.extent {
                case .unavailable: loc["extent"] = "unavailable"
                case .point(let start): loc["extent"] = "point"; loc["startUTF8"] = start
                case .exact(let start, let end): loc["extent"] = "exact"; loc["startUTF8"] = start; loc["endUTF8Exclusive"] = end
                case .containing(let start, let end): loc["extent"] = "containing"; loc["startUTF8"] = start; loc["endUTF8Exclusive"] = end
                }
                if let line = source.line { loc["line"] = line }; if let column = source.column { loc["column"] = column }
                value["source"] = loc
            }
            if let resource = issue.resource {
                let name: String
                switch resource {
                case .sourceBytes: name = "sourceBytes"
                case .outputBytes: name = "outputBytes"
                case .loopIterations: name = "loopIterations"
                case .nestingDepth: name = "nestingDepth"
                case .renderingDepth: name = "renderingDepth"
                case .renderSteps: name = "renderSteps"
                case .contextValues: name = "contextValues"
                case .registryEntries: name = "registryEntries"
                case .registryNameBytes: name = "registryNameBytes"
                case .registryNameLength: name = "registryNameLength"
                case .dependencyTemplates: name = "dependencyTemplates"
                case .dependencyNameBytes: name = "dependencyNameBytes"
                case .other(let text): name = text
                }
                value["resource"] = name
            }
            let status: Int32
            switch issue.code {
            case .syntax: status = 4
            case .invalidValue, .invalidJSON: status = 3
            case .invalidConfiguration: status = 2
            case .limitExceeded: status = 6
            case .runtime, .recoverableHost, .systemUnavailable: status = 5
            // Contract findings are not thrown; a check reports them with status 9.
            default: status = 5
            }
            return (status, value)
        }
        if let e = error as? LiquidTemplateRegistry.AdmissionError {
            switch e {
            case .invalidLimits, .duplicateName:
                return (2, item("liquid.invalid_configuration", "admission", "Invalid registry configuration"))
            case .limitExceeded(let capacity):
                var value = item("liquid.limit_exceeded", "admission", "Registry capacity exceeded")
                switch capacity {
                case .entryCount: value["resource"] = "registryEntries"
                case .totalNameUTF8Bytes: value["resource"] = "registryNameBytes"
                case .nameUTF8Bytes: value["resource"] = "registryNameLength"
                }
                return (6, value)
            }
        }
        if let e = error as? LiquidError {
            switch e.code {
            case .syntax: return (4, item("liquid.syntax", "compilation", e.description))
            case .runtime: return (5, item("liquid.runtime", stage.rawValue, e.description))
            case .invalidValue: return (3, item("liquid.invalid_value", stage.rawValue, e.description))
            case .limitExceeded:
                var value = item("liquid.limit_exceeded", stage.rawValue, e.description)
                // The engine's limit name identifies the resource, but nestingDepth
                // does not distinguish syntax/value depth from evaluator depth.
                if e.message != "nestingDepth" { value["resource"] = e.message }
                return (6, value)
            case .invalidConfiguration: return (2, item(e.code.rawValue, e.phase.rawValue, e.description))
            default: return (5, item(e.code.rawValue, e.phase.rawValue, e.description))
            }
        }
        switch stage {
        case .arguments: return (2, item("cli.usage.invalid", "arguments", String(describing: error)))
        case .input: return (3, item("cli.input.invalid", "input", String(describing: error)))
        case .output: return (7, item("cli.output.failed", "output", String(describing: error)))
        default: return (70, item("cli.internal", stage.rawValue, String(describing: error)))
        }
    }
    static func emit(_ diagnostics: [[String: Any]], json: Bool) {
        if !json {
            for d in diagnostics { let message = d["message"] as? String ?? "Unknown error"; try? FileHandle.standardError.write(contentsOf: Data("liquid: \(message)\n".utf8)) }
            return
        }
        try? FileHandle.standardError.write(contentsOf: document(diagnostics))
    }

    static func document(_ diagnostics: [[String: Any]]) -> Data {
        let fallback: [String: Any] = ["code":"cli.diagnostics_overflow", "phase":"output", "severity":"error", "message":"Diagnostic output exceeds the presentation limit"]
        func encode(_ items: [[String: Any]]) -> Data? {
            // Avoid serializing unbounded callback-provided messages or names.
            func bounded(_ value: Any) -> Bool {
                if let string = value as? String { return string.utf8.count <= maximum }
                if let object = value as? [String: Any] { return object.allSatisfy { $0.key.utf8.count <= maximum && bounded($0.value) } }
                if let array = value as? [Any] { return array.count <= maximum && array.allSatisfy(bounded) }
                return true
            }
            guard bounded(items) else { return nil }
            let object: [String: Any] = ["kind":"liquid.diagnostics", "schemaVersion":1, "diagnostics":items]
            guard let data = try? CLIJSON.compact(CLIJSON.value(object)), data.count < maximum else { return nil }
            return data + Data([10])
        }
        return encode(diagnostics) ?? encode([fallback])!
    }
}
