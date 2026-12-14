// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid

/// The command table is shared by argument validation and help presentation.
struct CLICommandModel {
    enum Operation: Equatable { case render, validate, inspectTemplate, inspectDependencies }
    let operation: Operation
    let path: String
    let options: [String: String]
    let optionPositions: [String: Int]
    let strictFilters: Bool
    var syntaxMode: LiquidSyntaxMode { LiquidSyntaxMode(rawValue: options["--syntax-mode"] ?? "lax")! }
    var format: String { options["--format"] ?? "text" }

    struct Definition {
        let title: String
        let syntax: String
        let options: [String]
        let example: String
    }
    static let common = ["--syntax-mode", "--diagnostics"]
    static let optionDescriptions: [String: String] = [
        "--syntax-mode": "lax|strict|strict2; default lax",
        "--diagnostics": "text|json on stderr; default text",
        "--data": "PATH to JSON object; '-' uses stdin",
        "--data-pointer": "JSON Pointer selecting the context object in --data",
        "--partials": "DIR containing explicit .liquid partials",
        "--output": "PATH for atomic complete output",
        "--metrics": "PATH for separate metrics JSON",
        "--strict-filters": "fail on unknown filters; default off",
        "--format": "text|json; default text"
    ]
    static func definition(_ op: Operation) -> Definition {
        switch op {
        case .render: return .init(title: "Render a template", syntax: "render TEMPLATE", options: common + ["--data", "--data-pointer", "--partials", "--output", "--metrics", "--strict-filters"], example: "liquid render page.liquid --data context.json")
        case .validate: return .init(title: "Validate template syntax", syntax: "validate TEMPLATE", options: common, example: "liquid validate page.liquid --syntax-mode strict")
        case .inspectTemplate: return .init(title: "Inspect a template", syntax: "inspect template TEMPLATE", options: common + ["--format"], example: "liquid inspect template page.liquid --format json")
        case .inspectDependencies: return .init(title: "Inspect partial dependencies", syntax: "inspect dependencies TEMPLATE", options: common + ["--format", "--partials"], example: "liquid inspect dependencies page.liquid --partials snippets")
        }
    }
    static let rootHelp = """
    Swift-Liquid — Shopify Liquid templates in Swift
    Usage: liquid render|validate|inspect|analyze ...
      liquid render TEMPLATE
      liquid validate TEMPLATE
      liquid inspect template TEMPLATE
      liquid inspect dependencies TEMPLATE
      liquid analyze TEMPLATE [--dependencies]
      liquid --help | --version
    Use 'liquid COMMAND --help' for options. TEMPLATE may be '-' for stdin.
    Exit: 0 success, 2 usage, 3 input, 4 syntax, 5 rendering, 6 limit, 7 output, 8 cancellation, 70 internal.
    Example: liquid validate page.liquid
    """
    static func help(_ op: Operation) -> String {
        let definition = definition(op)
        let options = definition.options.map { "  \($0)  \(optionDescriptions[$0]!)" }.joined(separator: "\n")
        return "\(definition.title)\nUsage: liquid \(definition.syntax) [OPTIONS]\n\(options)\nTEMPLATE may be '-' for stdin; '--' ends options.\nOutput goes to stdout or --output; diagnostics go to stderr.\nExit: 0 success, 2 usage, 3 input, 4 syntax, 5 rendering, 6 limit, 7 output, 8 cancellation, 70 internal.\nExample: \(definition.example)"
    }
    static func validateDiagnosticSelectors(_ args: [String]) throws {
        var count = 0, index = 0
        while index < args.count && args[index] != "--" {
            if args[index] == "--diagnostics" {
                count += 1
                guard count == 1, index + 1 < args.count, ["text", "json"].contains(args[index + 1]) else { throw CLIError("Invalid or duplicate --diagnostics") }
                index += 1
            }
            index += 1
        }
    }
    static func requestedHelp(_ args: [String]) throws -> String? {
        let beforeEnd = Array(args.prefix { $0 != "--" })
        guard beforeEnd.contains("--help") || beforeEnd == ["-h"] else { return nil }
        var clean: [String] = []; var i = 0
        while i < beforeEnd.count {
            if beforeEnd[i] == "--diagnostics" { i += 2; continue }
            if beforeEnd[i] != "--help" && beforeEnd[i] != "-h" { clean.append(beforeEnd[i]) }
            i += 1
        }
        guard beforeEnd.filter({ $0 == "--help" || $0 == "-h" }).count == 1, beforeEnd.count == args.count else { throw CLIError("Invalid help invocation") }
        switch clean {
        case []: return rootHelp
        case ["render"]: return help(.render)
        case ["validate"]: return help(.validate)
        case ["inspect"]:
            return "Inspect template structure or dependencies.\nUsage: liquid inspect template|dependencies TEMPLATE [OPTIONS]\nUse the selected subcommand with --help for its options.\nExample: liquid inspect template page.liquid"
        case ["analyze"]:
            return help(.inspectTemplate) + "\nCompatibility: liquid analyze TEMPLATE [--dependencies] [--partials DIR] [--format text|json].\nExample: liquid analyze page.liquid --dependencies"
        case ["inspect", "template"]: return help(.inspectTemplate)
        case ["inspect", "dependencies"]: return help(.inspectDependencies)
        default: throw CLIError("Invalid help invocation")
        }
    }
    static let valueOptions: Set<String> = ["--data", "--data-pointer", "--partials", "--output", "--syntax-mode", "--format", "--metrics", "--diagnostics"]

    static func parse(_ args: [String]) throws -> CLICommandModel {
        guard let command = args.first else { throw CLIError("Missing command") }
        var index = 1
        var operation: Operation
        var compatibility = false
        switch command {
        case "render": operation = .render
        case "validate": operation = .validate
        case "analyze": operation = .inspectTemplate; compatibility = true
        case "inspect":
            guard args.count > 1 else { throw CLIError("Missing inspection kind") }
            switch args[1] { case "template": operation = .inspectTemplate; case "dependencies": operation = .inspectDependencies; default: throw CLIError("Unknown inspection kind") }
            index = 2
        default: throw CLIError("Expected render, validate, inspect, or analyze")
        }
        var path: String?; var options: [String: String] = [:]; var positions: [String: Int] = [:]
        var strict = false; var deps = false; var end = false
        while index < args.count {
            let arg = args[index]
            if !end && arg == "--" { end = true }
            else if !end && arg == "--strict-filters" {
                guard !strict else { throw CLIError("Duplicate --strict-filters") }
                guard operation == .render else { throw CLIError("Option not supported for this command") }
                strict = true
            }
            else if !end && arg == "--dependencies" {
                guard !deps else { throw CLIError("Duplicate --dependencies") }
                guard compatibility else { throw CLIError("--dependencies requires analyze") }
                deps = true
            }
            else if !end && valueOptions.contains(arg) {
                let position = index
                index += 1
                guard index < args.count, !args[index].hasPrefix("--") else { throw CLIError("Missing value for \(arg)") }
                guard options[arg] == nil else { throw CLIError("Duplicate \(arg)") }
                let value = args[index]
                let allowedHere = Set(definition(operation).options).contains(arg) || (compatibility && arg == "--partials")
                guard allowedHere else { throw CLIError("Option not supported for this command") }
                if arg == "--syntax-mode", LiquidSyntaxMode(rawValue: value) == nil { throw CLIError("Syntax mode must be lax, strict, or strict2") }
                if arg == "--format", !["text", "json"].contains(value) { throw CLIError("Format must be text or json") }
                if arg == "--diagnostics", !["text", "json"].contains(value) { throw CLIError("Diagnostics must be text or json") }
                if arg == "--metrics", value == "-" { throw CLIError("--metrics requires a file path") }
                if arg == "--data-pointer", (try? JSONPointer(parsing: value)) == nil { throw CLIError("--data-pointer must be a JSON Pointer such as /site") }
                if arg == "--data", value == "-", path == "-" { throw CLIError("Only one input may read stdin", code: "cli.usage.stdin_conflict") }
                options[arg] = value; positions[arg] = position
            } else if !end && arg.hasPrefix("-") && arg != "-" { throw CLIError("Unknown option \(arg)") }
            else {
                guard path == nil else { throw CLIError("Expected exactly one template path") }
                if arg == "-", options["--data"] == "-" { throw CLIError("Only one input may read stdin", code: "cli.usage.stdin_conflict") }
                path = arg
            }
            index += 1
        }
        guard let path else { throw CLIError("Missing template path") }
        guard LiquidSyntaxMode(rawValue: options["--syntax-mode"] ?? "lax") != nil else { throw CLIError("Syntax mode must be lax, strict, or strict2") }
        guard ["text", "json"].contains(options["--format"] ?? "text") else { throw CLIError("Format must be text or json") }
        guard ["text", "json"].contains(options["--diagnostics"] ?? "text") else { throw CLIError("Diagnostics must be text or json") }
        if deps { guard compatibility else { throw CLIError("--dependencies requires analyze") }; operation = .inspectDependencies }
        let allowed = Set(definition(operation).options.filter { $0 != "--strict-filters" })
        guard options.keys.allSatisfy({ allowed.contains($0) }), (!strict || operation == .render) else { throw CLIError("Option not supported for this command") }
        if options["--metrics"] == "-" { throw CLIError("--metrics requires a file path") }
        if options["--data-pointer"] != nil, options["--data"] == nil { throw CLIError("--data-pointer requires --data") }
        if path == "-" && options["--data"] == "-" { throw CLIError("Only one input may read stdin", code: "cli.usage.stdin_conflict") }
        return .init(operation: operation, path: path, options: options, optionPositions: positions, strictFilters: strict)
    }
}
