// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WASILibc)
import WASILibc
#endif

@main
struct LiquidCommand {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let json = CLIDiagnostics.jsonSelected(arguments)
        var stage: CLIStage = .arguments
        do {
            try await run(arguments, stage: &stage)
            CLIDiagnostics.emit([], json: json)
        } catch {
            let (code, diagnostic) = CLIDiagnostics.issue(error, stage: stage)
            CLIDiagnostics.emit([diagnostic], json: json)
            exit(code)
        }
    }

    static func run(_ arguments: [String], stage: inout CLIStage) async throws {
        if arguments.isEmpty { print(CLICommandModel.rootHelp); return }
        if arguments == ["--version"] { print("Swift-Liquid \(CLIReleaseIdentity.display)"); return }
        if arguments.prefix(while: { $0 != "--" }).contains("--help") || arguments == ["-h"] {
            try CLICommandModel.validateDiagnosticSelectors(arguments)
            if let help = try CLICommandModel.requestedHelp(arguments) { print(help); return }
        }
        var command = try CLICommandModel.parse(arguments)
        var configuration: CLIContractConfiguration?
        if let configPath = command.options["--contract-config"] {
            stage = .input
            configuration = try CLIContractConfiguration(path: configPath)
            if command.operation == .check, command.options["--partials"] == nil, let partials = configuration?.partials {
                command.options["--partials"] = partials
                command.optionPositions["--partials"] = -1
            }
        }
        let path = command.path, options = command.options, mode = command.syntaxMode
        let profile = try command.extensionProfile()
        var inputs = path == "-" ? [] : [URL(fileURLWithPath: path)]
        if let configPath = options["--contract-config"] { inputs.append(URL(fileURLWithPath: configPath)) }
        if let dataPath = options["--data"], dataPath != "-" { inputs.append(URL(fileURLWithPath: dataPath)) }
        var files: [PartialFile] = []
        var destinations: [String] = []
        var metricsFile: MetricsFile?
        // Preflight roles in their argument order; partial names are discovered
        // before any source is read, and earlier destinations are rechecked.
        let roles = ["--partials", "--output", "--metrics"].filter { options[$0] != nil }
            .sorted { command.optionPositions[$0]! < command.optionPositions[$1]! }
        for role in roles {
            guard let value = options[role] else { continue }
            if role == "--partials" {
                stage = .input
                files = try CLIFileSafety.discover(value, dependencies: command.operation == .inspectDependencies)
                inputs += files.map(\.url)
                try CLIFileSafety.validate(destinations: destinations, inputs: inputs)
            } else {
                let protected = inputs + destinations.map { URL(fileURLWithPath: $0) }
                if role == "--metrics" {
                    stage = .output
                    // MetricsFile performs the same protected-role preflight once.
                    metricsFile = try MetricsFile(path: value, inputs: protected, output: nil)
                } else {
                    try CLIFileSafety.validate(destinations: [value], inputs: protected)
                }
                destinations.append(value)
            }
        }
        stage = .input
        let source = try readText(path, maximumBytes: LiquidLimits.default.sourceBytes)
        if command.operation == .inspectDependencies {
            let partials = try readDependencyPartials(files, rootSourceBytes: source.utf8.count)
            stage = .inspection
            let result = try LiquidEngine().inspectDependenciesForCLI(template: source, templates: partials, syntaxMode: mode)
            stage = .output
            try writeDependencies(result, format: command.format)
            return
        }
        var context: LiquidObject = [:]
        if let dataPath = options["--data"] {
            context = try CLIJSON.context(readText(dataPath, maximumBytes: 8_388_608, isSource: false),
                                          path: dataPath, pointer: options["--data-pointer"])
        }
        let partialSources = try readPartialSources(files, rootSourceBytes: source.utf8.count)
        stage = .compilation
        let template: LiquidTemplate
        do { template = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile, compilationSourceID: .root) }
        catch let error as LiquidError { throw CLIParsingFailure(underlying: error, partialName: nil) }
        if command.operation == .validate { stage = .output; print("Valid Liquid template."); return }
        if command.operation == .inspectContract {
            stage = .inspection
            let contract = try LiquidEngine().inspectContract(template)
            let schemas = try configuration?.schemas() ?? [:]
            stage = .output
            try writeContract(contract, format: command.format, namedTypes: schemas)
            return
        }
        if command.operation == .check {
            stage = .input
            let configuration = configuration ?? CLIContractConfiguration()
            let environment = LiquidContractEnvironment(namedTypes: try configuration.schemas(), globals: configuration.globals,
                partials: Dictionary(partialSources, uniquingKeysWith: { first, _ in first }),
                strict: command.strict || configuration.strict)
            stage = .inspection
            let findings = try LiquidEngine().checkContract(template, in: environment)
            stage = .output
            try writeFindings(findings, path: path, sources: [.root: (path, source)], format: command.format,
                              report: options["--output"].map { URL(fileURLWithPath: $0) })
            return
        }
        if command.operation == .inspectTemplate {
            stage = .inspection
            let result = try LiquidEngine().inspect(template)
            stage = .output
            try writeInspection(result, format: command.format)
            return
        }
        var partials: [String: LiquidTemplate] = [:]
        for (name, partialSource) in partialSources {
            do { partials[name] = try LiquidTemplate(partialSource, syntaxMode: mode, extensionProfile: profile,
                                                      compilationSourceID: .partial(name)) }
            catch let error as LiquidError { throw CLIParsingFailure(underlying: error, partialName: name) }
        }
        let engine = LiquidEngine(strictFilters: command.strictFilters)
        stage = .rendering
        let report = try await engine.renderReport(template, context: context,
            options: command.parts
                ? .init(composition: .parsed(partials), collectMetrics: metricsFile != nil, recordParts: LiquidPartRecording())
                : .init(composition: .parsed(partials), collectMetrics: metricsFile != nil))
        let metrics = report.metrics
        stage = .output
        let output = command.parts
            ? String(decoding: try CLIJSON.pretty(.array(try (report.parts ?? []).map { try $0.json })), as: UTF8.self) + "\n"
            : report.output
        try CLIFileSafety.validate(destinations: destinations, inputs: inputs)
        let bytes = Data(output.utf8)
        if let destination = options["--output"] { try CLIFileSafety.write(bytes, to: URL(fileURLWithPath: destination)) }
        else { try FileHandle.standardOutput.write(contentsOf: bytes) }
        if let metricsFile, let metrics {
            try CLIFileSafety.validate(destinations: destinations, inputs: inputs)
            let outputInputs = options["--output"].map { [URL(fileURLWithPath: $0)] } ?? []
            try CLIFileSafety.validate(destinations: [metricsFile.url.path], inputs: inputs + outputInputs)
            try metricsFile.write(metrics)
        }
    }

    private static func writeInspection(_ result: LiquidTemplateInspection, format: String) throws {
        let output: String
        if format == "json" {
            output = String(decoding: try CLIJSON.pretty(result.json), as: UTF8.self)
        } else {
            func list(_ names: [String]) throws -> String {
                String(decoding: try CLIJSON.compact(CLIJSON.strings(names)), as: UTF8.self)
            }
            output = """
            Variable roots: \(try list(result.variableRoots))
            Filter names: \(try list(result.filterNames))
            Literal partial names: \(try list(result.literalPartialNames))
            Dynamic partial references: \(result.hasDynamicPartials ? "yes" : "no")
            """
        }
        try FileHandle.standardOutput.write(contentsOf: Data((output + "\n").utf8))
    }

    static func readText(_ path: String, maximumBytes: Int, isSource: Bool = true) throws -> String {
        let handle = path == "-" ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { if path != "-" { try? handle.close() } }
        var bytes = Data()
        while let chunk = try handle.read(upToCount: min(65_536, maximumBytes + 1 - bytes.count)), !chunk.isEmpty {
            bytes.append(chunk)
            guard bytes.count <= maximumBytes else { if isSource { throw LiquidError.limitExceeded("sourceBytes") }; throw CLIInputError("Input exceeds the configured byte capacity") }
        }
        guard let text = String(data: bytes, encoding: .utf8) else { throw CLIInputError("Input must be valid UTF-8") }
        return text
    }

    private static func readPartialSources(_ files: [PartialFile], rootSourceBytes: Int) throws -> [(String, String)] {
        var result: [(String, String)] = []
        var remaining = LiquidLimits.default.sourceBytes - rootSourceBytes
        for file in files {
            let source = try readText(file.url.path, maximumBytes: remaining)
            remaining -= source.utf8.count
            result.append((file.name, source))
        }
        return result
    }
}
